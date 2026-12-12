// App Store screenshot compositor: background art + localized headline + framed real screenshot.
// CoreText does the text shaping, so Arabic/Urdu (RTL), Thai, Devanagari, Bengali and CJK all render correctly.
// Build: swiftc -O Scripts/store/compose.swift -o /tmp/compose
// Run:   /tmp/compose manifest.json      (manifest = [Job])
import AppKit

struct Job: Decodable {
    let bg: String, shot: String, out: String
    let title: String, accent: String, sub: String
    let color: String            // accent hex, e.g. "#FF4FD8"
    let width: Int, height: Int
    let device: String           // "iphone" | "ipad"
}

func color(_ hex: String, _ a: CGFloat = 1) -> NSColor {
    var v: UInt64 = 0; Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
    return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
}

func titleString(_ job: Job, size: CGFloat) -> NSAttributedString {
    let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineHeightMultiple = 0.98; p.lineBreakMode = .byWordWrapping
    let s = NSMutableAttributedString(string: job.title, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: .heavy), .foregroundColor: NSColor.white, .paragraphStyle: p,
        .kern: -size * 0.012])
    let r = (job.title as NSString).range(of: job.accent)
    if r.location != NSNotFound { s.addAttribute(.foregroundColor, value: color(job.color), range: r) }
    return s
}

func subString(_ job: Job, size: CGFloat) -> NSAttributedString {
    let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineBreakMode = .byWordWrapping
    return NSAttributedString(string: job.sub, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: 0.78), .paragraphStyle: p])
}

func fit(_ make: (CGFloat) -> NSAttributedString, start: CGFloat, maxW: CGFloat, maxH: CGFloat) -> (NSAttributedString, CGSize) {
    var size = start
    while true {
        let s = make(size)
        let b = s.boundingRect(with: NSSize(width: 100_000, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        if b.height <= maxH && b.width <= maxW - 4 { return (s, CGSize(width: maxW, height: ceil(b.height))) }
        precondition(size > 18, "Caption too long: \(s.string)")
        size -= 2
    }
}

func render(_ job: Job) throws {
    let W = CGFloat(job.width), H = CGFloat(job.height)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: job.width, pixelsHigh: job.height, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { throw NSError(domain: "compose", code: 1) }
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.interpolationQuality = .high

    // 1. background art, aspect-fill
    NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
    if let bg = NSImage(contentsOfFile: job.bg) {
        let s = max(W / bg.size.width, H / bg.size.height)
        let w = bg.size.width * s, h = bg.size.height * s
        bg.draw(in: NSRect(x: (W - w) / 2, y: (H - h) / 2, width: w, height: h))
    }
    // legibility scrim behind the headline (top), fading out
    let scrim = NSGradient(colors: [NSColor(white: 0, alpha: 0.62), NSColor(white: 0, alpha: 0.0)])!
    scrim.draw(in: NSRect(x: 0, y: H * 0.55, width: W, height: H * 0.45), angle: -90)

    // 2. headline + sub (AppKit is bottom-left origin; compute top-down)
    let ipad = job.device == "ipad"
    let margin = W * (ipad ? 0.09 : 0.075)
    let topPad = H * 0.048
    let (title, tSize) = fit({ titleString(job, size: $0) }, start: ipad ? 150 : 124, maxW: W - margin * 2, maxH: H * (ipad ? 0.13 : 0.135))
    let (sub, sSize) = fit({ subString(job, size: $0) }, start: ipad ? 58 : 52, maxW: W - margin * 2, maxH: H * 0.045)
    var y = H - topPad - tSize.height
    title.draw(with: NSRect(x: margin, y: y, width: W - margin * 2, height: tSize.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
    y -= H * 0.014 + sSize.height
    sub.draw(with: NSRect(x: margin, y: y, width: W - margin * 2, height: sSize.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
    let textBottom = y

    // 3. device: real screenshot in a dark bezel, accent glow, bleeding off the bottom on iPhone
    guard let shot = NSImage(contentsOfFile: job.shot) else { throw NSError(domain: "compose", code: 2, userInfo: [NSLocalizedDescriptionKey: "missing \(job.shot)"]) }
    let devW = W * (ipad ? 0.84 : 0.83)
    let devH = devW * shot.size.height / shot.size.width
    let bezel = devW * (ipad ? 0.022 : 0.032)
    let screenRadius = devW * (ipad ? 0.03 : 0.125)
    let gap = H * 0.025
    let screen = NSRect(x: (W - devW) / 2, y: textBottom - gap - bezel - devH, width: devW, height: devH)
    let body = screen.insetBy(dx: -bezel, dy: -bezel)
    let bodyPath = NSBezierPath(roundedRect: body, xRadius: screenRadius + bezel, yRadius: screenRadius + bezel)

    ctx.saveGState()
    let glow = NSShadow(); glow.shadowColor = color(job.color, 0.55); glow.shadowBlurRadius = W * 0.07; glow.shadowOffset = .zero
    glow.set()
    NSColor(white: 0.04, alpha: 1).setFill(); bodyPath.fill()
    ctx.restoreGState()
    // metallic edge
    let edgePath = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: screenRadius + bezel - 2, yRadius: screenRadius + bezel - 2)
    edgePath.lineWidth = max(3, W * 0.0035)
    NSColor(white: 0.45, alpha: 1).setStroke(); edgePath.stroke()
    // screen
    ctx.saveGState()
    NSBezierPath(roundedRect: screen, xRadius: screenRadius, yRadius: screenRadius).setClip()
    shot.draw(in: screen)
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    // App Store rejects alpha: flatten to opaque RGB PNG
    guard let cg = rep.cgImage,
          let rgb = CGContext(data: nil, width: job.width, height: job.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw NSError(domain: "compose", code: 3) }
    rgb.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
    let outRep = NSBitmapImageRep(cgImage: rgb.makeImage()!)
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: job.out).deletingLastPathComponent(), withIntermediateDirectories: true)
    try outRep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: job.out))
}

let args = CommandLine.arguments
guard args.count > 1, let data = FileManager.default.contents(atPath: args[1]) else { print("usage: compose manifest.json"); exit(2) }
let jobs = try JSONDecoder().decode([Job].self, from: data)
var failed = 0
for j in jobs {
    autoreleasepool {
        do { try render(j) } catch { failed += 1; FileHandle.standardError.write("FAIL \(j.out): \(error)\n".data(using: .utf8)!) }
    }
}
print("rendered \(jobs.count - failed)/\(jobs.count)")
exit(failed == 0 ? 0 : 1)

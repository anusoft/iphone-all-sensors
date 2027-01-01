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
    // Highlight layouts. Every picture in them is a real capture or a frame from the app's own recap drawing code.
    var layout: String?          // "classic" (default) | "tilt" | "fan" | "front" | "pop"
    var angle: Double?           // tilt in degrees; positive leans left
    var left: String?, right: String?   // fan, front: pictures beside the centre device
    var sidesAreCards: Bool?     // plain rounded cards (recap frames) instead of devices
    var crop: [Double]?          // pop: x, y, width, height of the magnified part, 0...1 from the top left of the capture
    var at: Double?              // pop: where the middle of that part goes, 0...1 down the capture; default: where it comes from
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

/// Draws captures in a dark bezel with an accent glow.
struct Stage {
    let ctx: CGContext, W: CGFloat, ipad: Bool, accent: NSColor

    func bezel(_ width: CGFloat) -> CGFloat { width * (ipad ? 0.022 : 0.032) }

    func device(_ shot: NSImage, centre: NSPoint, width: CGFloat, angle: CGFloat, card: Bool = false) {
        let height = width * shot.size.height / shot.size.width
        let edge = card ? 0 : bezel(width), radius = card ? width * 0.06 : width * (ipad ? 0.03 : 0.125)
        let screen = NSRect(x: -width / 2, y: -height / 2, width: width, height: height)
        let body = screen.insetBy(dx: -edge, dy: -edge)
        ctx.saveGState()
        ctx.translateBy(x: centre.x, y: centre.y)
        ctx.rotate(by: angle * .pi / 180)
        ctx.saveGState()
        let glow = NSShadow(); glow.shadowColor = accent.withAlphaComponent(card ? 0.35 : 0.55); glow.shadowBlurRadius = W * 0.07; glow.shadowOffset = .zero
        glow.set()
        NSColor(white: 0.04, alpha: 1).setFill()
        NSBezierPath(roundedRect: body, xRadius: radius + edge, yRadius: radius + edge).fill()
        ctx.restoreGState()
        if !card {
            let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: radius + edge - 2, yRadius: radius + edge - 2)
            rim.lineWidth = max(3, W * 0.0035)
            NSColor(white: 0.45, alpha: 1).setStroke(); rim.stroke()
        }
        ctx.saveGState()
        NSBezierPath(roundedRect: screen, xRadius: radius, yRadius: radius).setClip()
        shot.draw(in: screen)
        ctx.restoreGState()
        ctx.restoreGState()
    }

    /// Lifts one part of the capture off the screen, larger, over the place it comes from or over an empty part of the page.
    func magnify(_ shot: NSImage, crop: [CGFloat], at: CGFloat?, centre: NSPoint, width: CGFloat) {
        guard let image = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let pw = CGFloat(image.width), ph = CGFloat(image.height)
        guard let part = image.cropping(to: CGRect(x: crop[0] * pw, y: crop[1] * ph, width: crop[2] * pw, height: crop[3] * ph)) else { return }
        let height = width * ph / pw, scale = (W * 0.93) / (crop[2] * width)
        let w = crop[2] * width * scale, h = crop[3] * height * scale
        let y = centre.y + height / 2 - (at ?? crop[1] + crop[3] / 2) * height
        let box = NSRect(x: (W - w) / 2, y: y - h / 2, width: w, height: h), radius = W * 0.035
        let path = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
        ctx.saveGState()
        let shade = NSShadow(); shade.shadowColor = NSColor(white: 0, alpha: 0.85); shade.shadowBlurRadius = W * 0.06; shade.shadowOffset = NSSize(width: 0, height: -W * 0.015)
        shade.set(); NSColor.black.setFill(); path.fill()
        ctx.restoreGState()
        ctx.saveGState()
        path.setClip(); ctx.interpolationQuality = .high
        NSImage(cgImage: part, size: NSSize(width: part.width, height: part.height)).draw(in: box)
        ctx.restoreGState()
        ctx.saveGState()
        let glow = NSShadow(); glow.shadowColor = accent; glow.shadowBlurRadius = W * 0.02; glow.shadowOffset = .zero; glow.set()
        path.lineWidth = W * 0.005; accent.setStroke(); path.stroke()
        ctx.restoreGState()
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

    // 3. the real screenshot(s)
    guard let shot = NSImage(contentsOfFile: job.shot) else { throw NSError(domain: "compose", code: 2, userInfo: [NSLocalizedDescriptionKey: "missing \(job.shot)"]) }
    let stage = Stage(ctx: ctx, W: W, ipad: ipad, accent: color(job.color))
    let gap = H * 0.025, ratio = shot.size.height / shot.size.width
    func topCentre(_ width: CGFloat, drop: CGFloat = 0) -> NSPoint {
        NSPoint(x: W / 2, y: textBottom - gap - drop - stage.bezel(width) - width * ratio / 2)
    }
    switch job.layout ?? "classic" {
    case "tilt":
        let width = W * (ipad ? 0.82 : 0.80)
        let angle = CGFloat(job.angle ?? 7)
        // A turned device needs more room above its higher corner.
        stage.device(shot, centre: topCentre(width, drop: abs(sin(angle * .pi / 180)) * width * 0.42), width: width, angle: angle)
    case "fan", "front":
        // fan: side pictures behind the centre device. front: over its lower corners, for screens with little there.
        let front = job.layout == "front"
        let width = W * (front ? (ipad ? 0.74 : 0.74) : (ipad ? 0.62 : 0.66))
        let centre = topCentre(width, drop: front ? 0 : H * 0.012)
        let cards = job.sidesAreCards ?? false
        func sides() throws {
            for (path, sign) in [(job.left, CGFloat(-1)), (job.right, CGFloat(1))] {
                guard let path else { continue }
                guard let picture = NSImage(contentsOfFile: path) else { throw NSError(domain: "compose", code: 2, userInfo: [NSLocalizedDescriptionKey: "missing \(path)"]) }
                let side = front ? W * (ipad ? 0.34 : cards ? 0.43 : 0.40) : width * 0.84
                let tall = side * picture.size.height / picture.size.width
                let at = front ? NSPoint(x: W / 2 + sign * W * 0.262, y: tall * (cards ? 0.37 : 0.40))
                    : NSPoint(x: W / 2 + sign * W * (ipad ? 0.285 : 0.30), y: centre.y - H * 0.012)
                stage.device(picture, centre: at, width: side, angle: -sign * (front ? 6 : 9), card: cards)
            }
        }
        if !front { try sides() }
        stage.device(shot, centre: centre, width: width, angle: 0)
        if front { try sides() }
    case "pop":
        let width = W * (ipad ? 0.78 : 0.76)
        let centre = topCentre(width)
        stage.device(shot, centre: centre, width: width, angle: 0)
        if let c = job.crop, c.count == 4 { stage.magnify(shot, crop: c.map { CGFloat($0) }, at: job.at.map { CGFloat($0) }, centre: centre, width: width) }
    default:
        let width = W * (ipad ? 0.84 : 0.83)
        stage.device(shot, centre: topCentre(width), width: width, angle: 0)
    }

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

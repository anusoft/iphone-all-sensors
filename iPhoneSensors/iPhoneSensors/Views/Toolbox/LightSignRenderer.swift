import CoreText
import MetalKit
import SwiftUI

/// The editor decides when motion is appropriate (including Reduce Motion).
/// A sign that hasn't played fits the entire message. Pause keeps the last
/// frame in place, including the motion of the material and the 3D camera.
struct SignStage: UIViewRepresentable {
    let design: SignDesign
    let playing: Bool

    func makeUIView(context: Context) -> SignScreen { SignScreen() }

    func updateUIView(_ view: SignScreen, context: Context) {
        view.configure(design, playing: playing)
    }

    static func dismantleUIView(_ view: SignScreen, coordinator: ()) {
        view.isPaused = true
    }
}

private enum SignFlow {
    case horizontal, vertical, fit
}

/// Construct the ink once per edit, never in the animation loop. Every line is
/// shaped as a whole. Core Text supplies fallback fonts, ligatures, combining
/// marks, emoji and the actual ink bounds rather than just the font's ascent.
private struct SignInk {
    let texture: MTLTexture
    let width: CGFloat
    let height: CGFloat
    let pixelsPerUnit: CGFloat

    init?(design: SignDesign, flow: SignFlow, aspect: CGFloat, queue: MTLCommandQueue) {
        let text = design.text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedFont = design.fontName.isEmpty ? nil : UIFont(name: design.fontName, size: 128)
        let font = selectedFont ?? .systemFont(ofSize: 128, weight: .heavy)
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: Self.color(design.hue)
        ])
        let full = CTLineCreateWithAttributedString(string)
        let bounds = CTLineGetImageBounds(full, nil)
        let hasText = !bounds.isEmpty && !bounds.isNull
        let hasInk = !design.strokes.isEmpty
        guard hasText || hasInk else { return nil }

        // All dimensions below are in multiples of the visible letter height.
        // The drawing keeps its 2:1 proportions, with room for a stroke centred
        // on the edge of the board. Reserve some breathing room between lines.
        let unit = hasText ? bounds.height : 128
        let drawingWidth: CGFloat = hasInk ? 2.1 : 0
        let gap: CGFloat = hasInk && hasText ? 0.24 : 0
        let total = (hasText ? bounds.width / unit : 0) + drawingWidth + gap
        // Leave short words intact in narrow previews. For a long static
        // message, aim for a paragraph with the same aspect as its viewport.
        let wrap: CGFloat
        switch flow {
        case .horizontal: wrap = total
        case .vertical: wrap = max(6, aspect / design.size)
        case .fit: wrap = max(6, sqrt(total * aspect * 1.25))
        }

        var lines: [(line: CTLine, bounds: CGRect)] = []
        let shortWord = text.count <= 10 && !text.contains(where: \.isWhitespace)
        if hasText && !shortWord && bounds.width / unit > wrap {
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var start = 0
            while start < string.length {
                var count = CTTypesetterSuggestLineBreak(typesetter, start, wrap * unit)
                if count == 0 {
                    count = (text as NSString).rangeOfComposedCharacterSequence(at: start).length
                }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                let box = CTLineGetImageBounds(line, nil)
                if !box.isEmpty { lines.append((line, box)) }
                start += count
            }
        } else if hasText {
            lines.append((full, bounds))
        }

        let lineWidth = lines.map { $0.bounds.width / unit }.max() ?? 0
        width = lineWidth + gap + drawingWidth
        let lineHeight = CGFloat(lines.count) * 1.22 - 0.22
        height = max(hasInk ? 1.1 : 1, lineHeight)
        guard width.isFinite, width > 0, height.isFinite else { return nil }
        // Bound both the longest texture edge and total storage. The mip chain
        // supplies antialiasing at small sizes and a soft bloom at larger ones.
        let density = min(576, 16_384 / max(width, height), sqrt(4_000_000 / (width * height)))
        let w = max(1, min(16_384, Int(ceil(width * density))))
        let h = max(1, min(16_384, Int(ceil(height * density))))
        pixelsPerUnit = CGFloat(h) / height
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { return nil }
        context.scaleBy(x: CGFloat(w) / width, y: CGFloat(h) / height)
        context.saveGState()
        context.scaleBy(x: 1 / unit, y: 1 / unit)
        context.textMatrix = .identity
        for (index, entry) in lines.enumerated() {
            let left = (lineWidth * unit - entry.bounds.width) / 2
            let top = (CGFloat(index) * 1.22 + (height - lineHeight) / 2) * unit
            context.textPosition = CGPoint(x: left - entry.bounds.minX,
                                           y: (height * unit - top) - bounds.maxY)
            CTLineDraw(entry.line, context)
        }
        context.restoreGState()
        if hasInk {
            context.translateBy(x: lineWidth + gap + 0.05, y: height / 2 + 0.5)
            context.scaleBy(x: 1, y: -1)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            for stroke in design.strokes {
                guard let first = stroke.points.first else { continue }
                let color = Self.color(stroke.hue).cgColor
                let diameter = stroke.width
                context.setStrokeColor(color)
                context.setFillColor(color)
                context.setLineWidth(diameter)
                if stroke.points.count == 1 {
                    context.fillEllipse(in: CGRect(x: 2 * first.x - diameter / 2,
                                                   y: first.y - diameter / 2,
                                                   width: diameter, height: diameter))
                } else {
                    context.move(to: CGPoint(x: 2 * first.x, y: first.y))
                    for p in stroke.points.dropFirst() {
                        context.addLine(to: CGPoint(x: 2 * p.x, y: p.y))
                    }
                    context.strokePath()
                }
            }
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true
        )
        descriptor.usage = .shaderRead
        guard let result = queue.device.makeTexture(descriptor: descriptor),
              let command = queue.makeCommandBuffer(),
              let blit = command.makeBlitCommandEncoder() else { return nil }
        result.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                       withBytes: bytes, bytesPerRow: context.bytesPerRow)
        blit.generateMipmaps(for: result)
        blit.endEncoding()
        command.commit()
        texture = result
    }

    private static func color(_ hue: Double) -> UIColor {
        UIColor(hue: hue, saturation: 0.92, brightness: 1, alpha: 1)
    }
}

private extension SignEffect {
    // Keep in sync with LightSignEffects.metal.
    var material: Float {
        switch self {
        case .neon: return 0
        case .led: return 1
        case .fire: return 2
        case .snow: return 3
        case .water: return 4
        case .rainbow: return 5
        case .chrome: return 6
        case .orbit: return 7
        }
    }
}

/// A single full-screen triangle samples the sign in local letter coordinates.
/// The fragment shader wraps these coordinates, so the trailing copy and the
/// incoming copy have identical spacing even when the screen rotates.
final class SignScreen: MTKView {
    private var design = SignDesign()
    private var ink: SignInk?
    private var needsInk = true
    private var hasPlayed = false
    private var previousTime: CFTimeInterval?
    private var elapsed = 0.0
    private var distance = 0.0
    private var pipeline: MTLRenderPipelineState?
    private var queue: MTLCommandQueue?

    init() {
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        isOpaque = true
        backgroundColor = .black
        isUserInteractionEnabled = false
        clearColor = MTLClearColorMake(0, 0, 0, 1)
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = false
        guard let device, let library = device.makeDefaultLibrary() else { return }
        queue = device.makeCommandQueue()
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "signVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "signFragment")
        descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
    }

    required init(coder: NSCoder) { super.init(coder: coder) }

    private var flow: SignFlow {
        guard hasPlayed else { return .fit }
        switch design.motion {
        case .left, .right: return .horizontal
        case .up, .down: return .vertical
        case .still: return .fit
        }
    }

    func configure(_ next: SignDesign, playing: Bool) {
        let was = flow
        if design != next {
            let editing = design.text != next.text || design.fontName != next.fontName ||
                design.strokes != next.strokes || design.motion != next.motion
            if editing || !playing {
                distance = 0
                hasPlayed = false
            }
            if editing || design.hue != next.hue || (flow == .vertical && design.size != next.size) {
                needsInk = true
            }
            design = next
        }
        let paused = !playing || design.isEmpty
        if !paused { hasPlayed = true }
        if flow != was { needsInk = true }
        if isPaused != paused {
            previousTime = nil
            isPaused = paused
            enableSetNeedsDisplay = paused
        }
        if paused { setNeedsDisplay() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        // Cap the cost on large iPads while keeping phone and preview edges sharp.
        let scale = min(traitCollection.displayScale, sqrt(2_400_000 / (size.width * size.height)))
        let next = CGSize(width: ceil(size.width * scale), height: ceil(size.height * scale))
        if drawableSize != next {
            drawableSize = next
            if flow != .horizontal { needsInk = true }
            if isPaused { setNeedsDisplay() }
        }
    }

    override func draw(_ rect: CGRect) {
        let size = bounds.size
        guard size.width > 0, size.height > 0, let queue, let pipeline else { return }
        if needsInk {
            ink = SignInk(design: design, flow: flow, aspect: size.width / size.height, queue: queue)
            needsInk = false
        }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let ink {
            if !isPaused {
                let now = CACurrentMediaTime()
                let dt = now - (previousTime ?? now)
                elapsed += dt
                distance += dt * design.speed
                previousTime = now
            }
            var uniforms = parameters(size, ink: ink)
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(ink.texture, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }

    private func parameters(_ size: CGSize, ink: SignInk) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        let dx: CGFloat = design.effect == .orbit ? 0.52 : 0.28
        let dy: CGFloat = design.effect == .fire || design.effect == .orbit ? 0.46 : 0.22
        let fitWidth = size.width / (ink.width + dx)
        let fitHeight = size.height / (ink.height + dy)
        let unit: CGFloat
        switch flow {
        case .horizontal: unit = fitHeight * design.size
        case .vertical: unit = min(fitWidth, size.height / (1 + dy)) * design.size
        case .fit: unit = min(fitWidth, fitHeight) * design.size
        }
        let spanX = size.width / unit
        let spanY = size.height / unit
        let horizontal = flow == .horizontal
        let length = horizontal ? ink.width : ink.height
        let span = horizontal ? spanX : spanY
        let period = max(length + 0.76, span)
        let forward = design.motion == .left || design.motion == .up
        let start = max(0, (length - span) / 2 + 0.13)
        let shift = (forward ? 1.0 : -1.0) * ((distance / unit).truncatingRemainder(dividingBy: period) - start)
        let travelX = horizontal ? shift : 0
        let travelY = flow == .vertical ? shift : 0
        return (
            SIMD4(Float(drawableSize.width), Float(drawableSize.height), Float(spanX), Float(spanY)),
            SIMD4(Float(ink.width), Float(ink.height), Float(ink.pixelsPerUnit), Float(unit * drawableSize.height / size.height)),
            SIMD4(Float(travelX), Float(travelY), horizontal ? Float(period) : 0, flow == .vertical ? Float(period) : 0),
            SIMD4(design.effect.material, Float(elapsed), Float(design.hue), 0)
        )
    }
}

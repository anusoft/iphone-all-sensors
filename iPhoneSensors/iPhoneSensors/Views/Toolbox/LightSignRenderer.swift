import CoreText
import MetalKit
import simd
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

/// An ordered light path. XY is the position in sign space, Z the fractional
/// arc length and W the original color. Each contour has its own moving head.
/// The second vector holds its phase, width, head spacing and local sampling step.
struct SignTrailDot {
    var point: SIMD4<Float>
    var style: SIMD4<Float>
}

enum SignTrail {
    struct Contour {
        var points: [SIMD2<Float>]
        var hue: Float
        var width: Float
    }

    // Trace the *shaped* type mask, including inner counters and combining
    // marks. This also works for fallback and bitmap glyphs with no CGPath.
    // Only the part before the drawing is scanned. Strokes use their real path.
    static func outlines(bytes: UnsafeRawPointer, rowBytes: Int, pixels: SIMD2<Int>,
                         size: SIMD2<Float>, textWidth: Float, hue: Float) -> [Contour] {
        guard textWidth > 0, size.x > 0, size.y > 0 else { return [] }
        let step = max(1, Int(ceil(Float(pixels.y) / (size.y * 92))))
        let end = min(pixels.x, Int((Float(pixels.x) * textWidth / size.x).rounded()))
        let width = (end + step - 1) / step
        let height = (pixels.y + step - 1) / step
        let stride = width + 2
        let scale = size / SIMD2(Float(pixels.x), Float(pixels.y)) * Float(step)
        var inside = [UInt8](repeating: 0, count: stride * (height + 2))
        let rgba = bytes.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            let row = min(pixels.y - 1, y * step + step / 2) * rowBytes
            for x in 0..<width {
                let col = min(end - 1, x * step + step / 2)
                if rgba[row + col * 4 + 3] > 85 { inside[(y + 1) * stride + x + 1] = 1 }
            }
        }

        // Clockwise directed edges around filled cells. At a diagonal contact
        // take the right turn first so two touching shapes remain separate.
        var edges = [UInt8](repeating: 0, count: inside.count)
        for y in 0..<height {
            for x in 0..<width {
                let a = y * stride + x
                let b = a + stride + 1
                if inside[b] == 0 { continue }
                if inside[b - stride] == 0 { edges[a] |= 1 }
                if inside[b + 1] == 0 { edges[a + 1] |= 2 }
                if inside[b + stride] == 0 { edges[b] |= 4 }
                if inside[b - 1] == 0 { edges[a + stride] |= 8 }
            }
        }
        let delta = [1, stride, -1, -stride]
        var contours: [Contour] = []
        for start in edges.indices where edges[start] != 0 {
            while edges[start] != 0 {
                var cursor = start
                var direction = edges[start].trailingZeroBitCount
                var path: [SIMD2<Float>] = []
                repeat {
                    let xy = SIMD2<Float>(Float(cursor % stride), Float(cursor / stride))
                    path.append(xy * scale - size / 2)
                    edges[cursor] &= ~(1 << direction)
                    cursor += delta[direction]
                    if cursor == start || edges[cursor] == 0 { break }
                    direction = edges[cursor] & (1 << ((direction + 1) % 4)) != 0
                        ? (direction + 1) % 4 : edges[cursor].trailingZeroBitCount
                } while true
                guard path.count >= 6 else { continue }
                var smoothed = path.indices.map { index in
                    let previous = path[(index + path.count - 1) % path.count]
                    let next = path[(index + 1) % path.count]
                    return (previous + 2 * path[index] + next) * 0.25
                }
                smoothed.append(smoothed[0])
                contours.append(Contour(points: smoothed, hue: hue, width: 0.026))
                if contours.count >= 2_048 { return contours }
            }
        }
        return contours
    }

    static func drawing(_ strokes: [SignStroke], centerX: Float) -> [Contour] {
        strokes.map { stroke in
            Contour(points: stroke.points.map {
                SIMD2<Float>(centerX + Float($0.x * 2 - 1), Float($0.y - 0.5))
            }, hue: Float(stroke.hue), width: Float(stroke.width))
        }
    }

    /// Resample by distance, so slow and fast strokes move at the same speed.
    /// A global distance budget keeps long messages and complex drafts bounded.
    static func dots(_ contours: [Contour]) -> [SignTrailDot] {
        let lengths = contours.map { contour in
            zip(contour.points, contour.points.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        }
        let step = max(0.011, lengths.reduce(0, +) / 24_000)
        var output: [SignTrailDot] = []
        for (index, path) in contours.enumerated() {
            guard let start = path.points.first else { continue }
            let length = lengths[index]
            let count = max(1, Int(ceil(length / step)))
            let spacing = length / Float(count)
            let offset = Float(index % 37) * 0.381966
            let heads = max(1, (length / 5).rounded())
            let style = SIMD4<Float>(offset, path.width, heads, spacing)
            var previous = start
            var distance: Float = 0
            var sample = 0
            for next in path.points.dropFirst() {
                let segment = simd_distance(previous, next)
                guard segment > 0 else { continue }
                while sample < count, Float(sample) * spacing < distance + segment {
                    let fraction = (Float(sample) * spacing - distance) / segment
                    let p = previous + (next - previous) * fraction
                    output.append(SignTrailDot(point: SIMD4(p.x, p.y, Float(sample) / Float(count), path.hue), style: style))
                    sample += 1
                }
                previous = next
                distance += segment
            }
            // A tap makes a single pulsing light, including zero-length strokes.
            if sample == 0 {
                output.append(SignTrailDot(point: SIMD4(start.x, start.y, 0, path.hue), style: style))
            }
        }
        return output
    }
}

/// Construct the ink once per edit, never in the animation loop. Every line is
/// shaped as a whole. Core Text supplies fallback fonts, ligatures, combining
/// marks, emoji and the actual ink bounds rather than just the font's ascent.
private struct SignInk {
    let texture: MTLTexture
    let width: CGFloat
    let height: CGFloat
    let pixelsPerUnit: CGFloat
    let trail: MTLBuffer?
    let trailCount: Int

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
        if design.effect.isTrail {
            var paths = SignTrail.outlines(bytes: bytes, rowBytes: context.bytesPerRow, pixels: .init(w, h),
                                            size: .init(Float(width), Float(height)), textWidth: Float(lineWidth),
                                            hue: Float(design.hue))
            paths += SignTrail.drawing(design.strokes, centerX: Float(lineWidth + gap + 1.05 - width / 2))
            let dots = SignTrail.dots(paths)
            trail = dots.withUnsafeBytes { raw in
                guard !raw.isEmpty, let base = raw.baseAddress else { return nil }
                return queue.device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
            }
            trailCount = trail == nil ? 0 : dots.count
        } else {
            trail = nil
            trailCount = 0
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

extension SignEffect {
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
        case .glass: return 8
        case .liquid: return 9
        case .iridescent: return 10
        case .kinetic: return 11
        case .splitFlap: return 12
        case .emboss: return 13
        case .letterpress: return 14
        case .glitch: return 15
        case .paper: return 16
        case .risograph: return 17
        case .plush: return 18
        case .gold: return 19
        case .echo: return 20
        case .fireworks: return 21
        case .neonTrail: return 22
        case .starTrail: return 23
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
    private var trailPipeline: MTLRenderPipelineState?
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
        descriptor.vertexFunction = library.makeFunction(name: "trailVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "trailFragment")
        let blend = descriptor.colorAttachments[0]
        blend?.isBlendingEnabled = true
        blend?.sourceRGBBlendFactor = .one
        blend?.destinationRGBBlendFactor = .one
        blend?.sourceAlphaBlendFactor = .zero
        blend?.destinationAlphaBlendFactor = .one
        trailPipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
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
            if editing || design.hue != next.hue || design.effect.isTrail != next.effect.isTrail ||
                (flow == .vertical && design.size != next.size) {
                needsInk = true
            }
            if design.effect.isTrail && next.effect.isTrail && design.resolvedTrailSpeed != next.resolvedTrailSpeed {
                // Keep the light at its current position while adjusting its pace.
                elapsed *= design.resolvedTrailSpeed / next.resolvedTrailSpeed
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
            if let trailPipeline, let trail = ink.trail, ink.trailCount > 0 {
                encoder.setRenderPipelineState(trailPipeline)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout.size(ofValue: uniforms), index: 0)
                encoder.setVertexBuffer(trail, offset: 0, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: ink.trailCount)
            }
        }
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }

    private func parameters(_ size: CGSize, ink: SignInk) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        let room = design.effect.isTrail || [.orbit, .kinetic, .echo, .paper, .splitFlap, .fireworks].contains(design.effect)
        let dx: CGFloat = room ? 0.56 : 0.32
        let dy: CGFloat = design.effect == .fire || room ? 0.52 : 0.28
        let time = design.effect.isTrail ? elapsed * design.resolvedTrailSpeed : elapsed
        let fitWidth = size.width / (ink.width + dx)
        let fitHeight = size.height / (ink.height + dy)
        let unit: CGFloat
        switch flow {
        case .horizontal:
            // Limit the letter height in a narrow player. At the default size
            // about three capitals, or the whole drawing, can travel together.
            unit = min(fitHeight, size.width / min(ink.width + dx, 2.15)) * design.size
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
            SIMD4(design.effect.material, Float(time), Float(design.hue), Float(design.resolvedTrailLength))
        )
    }
}

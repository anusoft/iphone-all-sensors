// Depth capture helpers for the Manual Camera (TrueDepth, LiDAR, dual/triple-camera depth).
//
// Everything here is plain data → plain data so it can be unit-tested without a camera:
//   AVDepthData / CVPixelBuffer ──► DepthGrid (meters, 0 = invalid)
//   DepthGrid ──► colour image, 16-bit PNG (millimeters), float32 .bin, PLY point cloud, JSON.
//
// Definitions (from AVDepthData.h):
//   • Depth types are meters; disparity types are 1/meter. A DepthGrid always stores meters.
//   • Unfiltered maps mark holes with NaN; filtered (hole-filled) maps have none.
//   • `accuracy == relative` means values are only good for ordering, not real distance.
//   • Calibration (intrinsics) is for the *sensor-oriented* camera frame; `oriented(_:)`
//     rotates/mirrors both the map and the intrinsics so exports match the upright image.
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - Model

struct DepthIntrinsics: Equatable {
    var fx: Double, fy: Double, cx: Double, cy: Double
}

struct DepthStats: Equatable {
    var minM: Float = 0
    var maxM: Float = 0
    var meanM: Float = 0
    var validFraction: Double = 0
    var validCount = 0
}

struct DepthGrid {
    var width: Int
    var height: Int
    /// Row-major, meters. `0` means "no measurement".
    var meters: [Float]
    /// Pixel format of the original map ("DepthFloat32", "DisparityFloat16", …).
    var sourceType = "unknown"
    var wasDisparity = false
    /// "absolute", "relative" or "unknown".
    var accuracy = "unknown"
    var filtered = false
    var qualityHigh: Bool?
    /// Pixels of *this* grid's size.
    var intrinsics: DepthIntrinsics?
    /// Intrinsics reference frame as delivered (before scaling), for the JSON sidecar.
    var intrinsicsReference: CGSize?
    /// Camera that produced the map ("LiDAR", "TrueDepth", "Dual camera"…).
    var source = "Depth camera"
    /// EXIF orientation (1–8) already applied to `meters`.
    var orientation = 1

    var count: Int { width * height }

    // MARK: Statistics

    var stats: DepthStats {
        var lo = Float.greatestFiniteMagnitude, hi: Float = 0, sum: Double = 0, n = 0
        for v in meters where v > 0 {
            lo = min(lo, v); hi = max(hi, v); sum += Double(v); n += 1
        }
        guard n > 0 else { return DepthStats() }
        return DepthStats(minM: lo, maxM: hi, meanM: Float(sum / Double(n)),
                          validFraction: Double(n) / Double(max(1, meters.count)), validCount: n)
    }

    /// Distance at a normalized point of the grid (0…1, top-left origin). nil = no measurement.
    func value(atNormalizedX nx: Double, y ny: Double) -> Float? {
        guard width > 0, height > 0 else { return nil }
        let x = min(width - 1, max(0, Int(nx * Double(width))))
        let y = min(height - 1, max(0, Int(ny * Double(height))))
        let v = meters[y * width + x]
        return v > 0 ? v : nil
    }

    /// Nearest-neighbour decimation so the long edge is at most `maxEdge` (no-op when already small).
    func decimated(maxEdge: Int) -> DepthGrid {
        let long = max(width, height)
        guard maxEdge > 0, long > maxEdge else { return self }
        let step = Int((Double(long) / Double(maxEdge)).rounded(.up))
        let nw = max(1, width / step), nh = max(1, height / step)
        var out = [Float](repeating: 0, count: nw * nh)
        for y in 0..<nh { for x in 0..<nw { out[y * nw + x] = meters[min(height - 1, y * step) * width + min(width - 1, x * step)] } }
        var g = self
        g.width = nw; g.height = nh; g.meters = out
        if let k = intrinsics {
            let sx = Double(nw) / Double(width), sy = Double(nh) / Double(height)
            g.intrinsics = DepthIntrinsics(fx: k.fx * sx, fy: k.fy * sy, cx: k.cx * sx, cy: k.cy * sy)
        }
        return g
    }

    // MARK: Orientation

    /// Applies an EXIF orientation (1–8) — the same convention ImageIO uses — to the map and
    /// to the intrinsics. `self.orientation` records the *composed* orientation.
    func oriented(_ exif: Int) -> DepthGrid {
        guard (2...8).contains(exif), width > 0, height > 0 else { return self }
        let w = width, h = height
        let swap = exif >= 5
        let nw = swap ? h : w, nh = swap ? w : h
        var out = [Float](repeating: 0, count: meters.count)
        for y in 0..<h {
            for x in 0..<w {
                let nx: Int, ny: Int
                switch exif {
                case 2: nx = w - 1 - x; ny = y
                case 3: nx = w - 1 - x; ny = h - 1 - y
                case 4: nx = x; ny = h - 1 - y
                case 5: nx = y; ny = x
                case 6: nx = h - 1 - y; ny = x
                case 7: nx = h - 1 - y; ny = w - 1 - x
                default: nx = y; ny = w - 1 - x            // 8
                }
                out[ny * nw + nx] = meters[y * w + x]
            }
        }
        var g = self
        g.width = nw; g.height = nh; g.meters = out
        if let k = intrinsics {
            let W = Double(w), H = Double(h)
            switch exif {
            case 2: g.intrinsics = DepthIntrinsics(fx: k.fx, fy: k.fy, cx: W - k.cx, cy: k.cy)
            case 3: g.intrinsics = DepthIntrinsics(fx: k.fx, fy: k.fy, cx: W - k.cx, cy: H - k.cy)
            case 4: g.intrinsics = DepthIntrinsics(fx: k.fx, fy: k.fy, cx: k.cx, cy: H - k.cy)
            case 5: g.intrinsics = DepthIntrinsics(fx: k.fy, fy: k.fx, cx: k.cy, cy: k.cx)
            case 6: g.intrinsics = DepthIntrinsics(fx: k.fy, fy: k.fx, cx: H - k.cy, cy: k.cx)
            case 7: g.intrinsics = DepthIntrinsics(fx: k.fy, fy: k.fx, cx: H - k.cy, cy: W - k.cx)
            default: g.intrinsics = DepthIntrinsics(fx: k.fy, fy: k.fx, cx: k.cy, cy: W - k.cx)
            }
        }
        g.orientation = DepthOrientation.compose(orientation, exif)
        return g
    }
}

enum DepthOrientation {
    /// EXIF orientation that turns the sensor-oriented buffer upright for a connection rotation
    /// angle (as produced by `AVCaptureDevice.RotationCoordinator`). `mirrored` matches a
    /// mirrored (selfie) preview.
    static func exif(angle: CGFloat, mirrored: Bool) -> Int {
        let a = Int((angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360).rounded() / 90) % 4
        let plain = [1, 6, 3, 8]
        let flipped = [2, 5, 4, 7]
        return (mirrored ? flipped : plain)[a]
    }

    /// Orientation equal to applying `a` and then `b` (each an EXIF value 1–8).
    static func compose(_ a: Int, _ b: Int) -> Int {
        if a == 1 { return b }
        if b == 1 { return a }
        // Brute force over a 2×3 probe image: find the orientation whose pixel placement matches.
        func place(_ o: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int) -> (Int, Int, Int, Int) {
            switch o {
            case 2: return (w - 1 - x, y, w, h)
            case 3: return (w - 1 - x, h - 1 - y, w, h)
            case 4: return (x, h - 1 - y, w, h)
            case 5: return (y, x, h, w)
            case 6: return (h - 1 - y, x, h, w)
            case 7: return (h - 1 - y, w - 1 - x, h, w)
            case 8: return (y, w - 1 - x, h, w)
            default: return (x, y, w, h)
            }
        }
        let w = 2, h = 3
        let p1 = place(a, 0, 0, w, h)
        let p2 = place(b, p1.0, p1.1, p1.2, p1.3)
        let q = place(a, 1, 0, w, h)
        let q2 = place(b, q.0, q.1, q.2, q.3)
        for o in 1...8 {
            let c = place(o, 0, 0, w, h), d = place(o, 1, 0, w, h)
            if c.0 == p2.0, c.1 == p2.1, d.0 == q2.0, d.1 == q2.1, c.2 == p2.2 { return o }
        }
        return b
    }
}

// MARK: - AVFoundation → DepthGrid

extension DepthGrid {
    /// Reads an `AVDepthData` map into meters. Calibration is scaled to the map size.
    static func make(from depthData: AVDepthData, source: String) -> DepthGrid? {
        var g = make(pixelBuffer: depthData.depthDataMap, formatType: depthData.depthDataType)
        g?.source = source
        g?.filtered = depthData.isDepthDataFiltered
        g?.accuracy = depthData.depthDataAccuracy == .absolute ? "absolute" : "relative"
        g?.qualityHigh = depthData.depthDataQuality == .high
        if let g, let cal = depthData.cameraCalibrationData {
            let ref = cal.intrinsicMatrixReferenceDimensions
            if ref.width > 0, ref.height > 0 {
                let m = cal.intrinsicMatrix
                let sx = Double(g.width) / Double(ref.width), sy = Double(g.height) / Double(ref.height)
                // simd columns: m[0][0]=fx, m[1][1]=fy, m[2][0]=cx, m[2][1]=cy
                var out = g
                out.intrinsics = DepthIntrinsics(fx: Double(m[0][0]) * sx, fy: Double(m[1][1]) * sy,
                                                 cx: Double(m[2][0]) * sx, cy: Double(m[2][1]) * sy)
                out.intrinsicsReference = ref
                return out
            }
        }
        return g
    }

    /// Reads any of the four AVDepthData pixel formats. Disparity (1/m) is converted to meters.
    static func make(pixelBuffer pb: CVPixelBuffer, formatType: OSType) -> DepthGrid? {
        let isDisparity = formatType == kCVPixelFormatType_DisparityFloat32 || formatType == kCVPixelFormatType_DisparityFloat16
        let is32 = formatType == kCVPixelFormatType_DepthFloat32 || formatType == kCVPixelFormatType_DisparityFloat32
        let is16 = formatType == kCVPixelFormatType_DepthFloat16 || formatType == kCVPixelFormatType_DisparityFloat16
        guard is32 || is16 else { return nil }
        #if !arch(arm64)
        if is16 { return nil }   // Float16 isn't available on Intel simulators
        #endif
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        guard w > 0, h > 0 else { return nil }
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = base.advanced(by: y * rowBytes)
            for x in 0..<w {
                var v: Float
                if is32 {
                    v = row.assumingMemoryBound(to: Float.self)[x]
                } else {
                    #if arch(arm64)
                    v = Float(row.assumingMemoryBound(to: Float16.self)[x])
                    #else
                    v = 0
                    #endif
                }
                if isDisparity { v = (v.isFinite && v > 0) ? 1 / v : 0 }
                out[y * w + x] = (v.isFinite && v > 0) ? v : 0
            }
        }
        var g = DepthGrid(width: w, height: h, meters: out)
        g.wasDisparity = isDisparity
        switch formatType {
        case kCVPixelFormatType_DepthFloat32: g.sourceType = "DepthFloat32"
        case kCVPixelFormatType_DepthFloat16: g.sourceType = "DepthFloat16"
        case kCVPixelFormatType_DisparityFloat32: g.sourceType = "DisparityFloat32"
        default: g.sourceType = "DisparityFloat16"
        }
        return g
    }
}

// MARK: - Visualization

enum DepthStyle: String, CaseIterable, Identifiable {
    case heat = "Heatmap", gray = "Grayscale", bands = "Bands"
    var id: String { rawValue }
}

enum DepthColor {
    /// Robust display range: 2nd–98th percentile of valid samples (at least 0.1 m wide).
    static func autoRange(_ g: DepthGrid) -> (near: Float, far: Float) {
        var sample: [Float] = []
        let stride = max(1, g.count / 4096)
        var i = 0
        while i < g.count { if g.meters[i] > 0 { sample.append(g.meters[i]) }; i += stride }
        guard sample.count >= 4 else { let s = g.stats; return (s.minM, max(s.maxM, s.minM + 0.1)) }
        sample.sort()
        let lo = sample[Int(Double(sample.count - 1) * 0.02)]
        let hi = sample[Int(Double(sample.count - 1) * 0.98)]
        return (lo, max(hi, lo + 0.1))
    }

    /// Google "Turbo" polynomial approximation; t in 0…1 → RGB 0…1.
    static func turbo(_ t: Float) -> (Float, Float, Float) {
        let x = min(1, max(0, t))
        let r = 0.13572138 + x * (4.61539260 + x * (-42.66032258 + x * (132.13108234 + x * (-152.94239396 + x * 59.28637943))))
        let g = 0.09140261 + x * (2.19418839 + x * (4.84296658 + x * (-14.18503333 + x * (4.27729857 + x * 2.82956604))))
        let b = 0.10667330 + x * (12.64194608 + x * (-60.58204836 + x * (110.36276771 + x * (-89.90310912 + x * 27.34824973))))
        return (min(1, max(0, r)), min(1, max(0, g)), min(1, max(0, b)))
    }

    /// RGBA8 (premultiplied; invalid pixels fully transparent). Near = warm / bright.
    static func rgba(_ g: DepthGrid, style: DepthStyle, near: Float, far: Float) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: g.count * 4)
        let span = max(far - near, 0.0001)
        for i in 0..<g.count {
            let z = g.meters[i]
            guard z > 0 else { continue }
            var t = 1 - min(1, max(0, (z - near) / span))          // 1 = nearest
            var r: Float, gg: Float, b: Float
            switch style {
            case .heat:
                (r, gg, b) = turbo(0.05 + 0.9 * t)                  // near → red end of turbo, far → blue
            case .gray:
                r = t; gg = t; b = t
            case .bands:
                t = (t * 8).rounded(.down) / 7
                (r, gg, b) = turbo(0.05 + 0.9 * min(1, t))
            }
            let o = i * 4
            px[o] = UInt8(r * 255); px[o + 1] = UInt8(gg * 255); px[o + 2] = UInt8(b * 255); px[o + 3] = 255
        }
        return px
    }

    static func image(_ g: DepthGrid, style: DepthStyle, near: Float, far: Float) -> CGImage? {
        guard g.width > 0, g.height > 0 else { return nil }
        let data = Data(rgba(g, style: style, near: near, far: far))
        guard let provider = CGDataProvider(data: data as CFData),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: g.width, height: g.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: g.width * 4, space: sRGB,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - Encoders

enum DepthEncode {
    /// 16-bit grayscale PNG, **millimeters**, 0 = no measurement, clamped to 65.535 m.
    static func png16Millimeters(_ g: DepthGrid) -> Data? {
        var bytes = [UInt8](repeating: 0, count: g.count * 2)
        for i in 0..<g.count {
            let mm = UInt16(min(65535, max(0, (g.meters[i] * 1000).rounded())))
            bytes[i * 2] = UInt8(mm >> 8); bytes[i * 2 + 1] = UInt8(mm & 0xFF)   // big-endian
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: g.width, height: g.height, bitsPerComponent: 16, bitsPerPixel: 16,
                                  bytesPerRow: g.width * 2, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Big.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return pngData(image)
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Raw little-endian float32, row-major, **meters**, 0 = no measurement.
    static func float32Meters(_ g: DepthGrid) -> Data {
        var d = Data(capacity: g.count * 4)
        for v in g.meters {
            var bits = v.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { d.append(contentsOf: $0) }
        }
        return d
    }

    /// Binary little-endian PLY. Camera frame of the *upright* image: +x right, +y down, +z forward
    /// (OpenCV convention), meters. Needs intrinsics; returns nil without them.
    /// `rgb` (width×height×3) colours the points when supplied.
    static func plyPointCloud(_ g: DepthGrid, rgb: [UInt8]?) -> Data? {
        guard let k = g.intrinsics, k.fx > 0, k.fy > 0 else { return nil }
        let useColor = rgb.map { $0.count == g.count * 3 } ?? false
        var count = 0
        for v in g.meters where v > 0 { count += 1 }
        var header = "ply\nformat binary_little_endian 1.0\n"
        header += "comment units meters; +x right, +y down, +z forward (OpenCV camera frame)\n"
        header += "element vertex \(count)\nproperty float x\nproperty float y\nproperty float z\n"
        if useColor { header += "property uchar red\nproperty uchar green\nproperty uchar blue\n" }
        header += "end_header\n"
        var d = Data(header.utf8)
        d.reserveCapacity(d.count + count * (useColor ? 15 : 12))
        for y in 0..<g.height {
            for x in 0..<g.width {
                let z = g.meters[y * g.width + x]
                guard z > 0 else { continue }
                // Pixel index → pixel-centre coordinate (+0.5), so orientation changes stay exact.
                var px = Float((Double(x) + 0.5 - k.cx) * Double(z) / k.fx).bitPattern.littleEndian
                var py = Float((Double(y) + 0.5 - k.cy) * Double(z) / k.fy).bitPattern.littleEndian
                var pz = z.bitPattern.littleEndian
                withUnsafeBytes(of: &px) { d.append(contentsOf: $0) }
                withUnsafeBytes(of: &py) { d.append(contentsOf: $0) }
                withUnsafeBytes(of: &pz) { d.append(contentsOf: $0) }
                if useColor, let rgb {
                    let o = (y * g.width + x) * 3
                    d.append(rgb[o]); d.append(rgb[o + 1]); d.append(rgb[o + 2])
                }
            }
        }
        return d
    }

    /// Resamples an encoded photo to the depth grid size (upright, EXIF applied) → RGB bytes.
    static func rgbSample(fromImageData data: Data, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0,
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height) * 2,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            rgb[i * 3] = rgba[i * 4]; rgb[i * 3 + 1] = rgba[i * 4 + 1]; rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }
        return rgb
    }
}

// MARK: - Capture records

/// A photo's depth map, ready to export (kept in memory until the next capture).
struct DepthCapture {
    var grid: DepthGrid
    var rgb: [UInt8]?
    var photoData: Data?
    var photoExtension: String
    var label: String
    var capturedAt: Date
}

struct DepthRenderSettings: Equatable {
    var style: DepthStyle = .heat
    var autoRange = true
    var near: Float = 0.2
    var far: Float = 4
}

/// One streamed frame prepared for display (built off the main thread).
struct DepthLiveFrame {
    /// Display-resolution grid (≤ 256 px on the long edge) — for the legend, readout and tap probe.
    /// Exports always use the full-resolution map, never this one.
    var grid: DepthGrid
    var image: CGImage?
    var near: Float
    var far: Float
    var stats: DepthStats
    var center: Float?
}

enum DepthLive {
    static let displayEdge = 256

    static func build(_ full: DepthGrid, settings: DepthRenderSettings, previousRange: (near: Float, far: Float)?) -> DepthLiveFrame {
        let g = full.decimated(maxEdge: displayEdge)
        var range: (near: Float, far: Float)
        if settings.autoRange {
            let target = DepthColor.autoRange(g)
            if let prev = previousRange {   // ease toward the new range so colours don't flicker
                range = (prev.near + (target.near - prev.near) * 0.3, prev.far + (target.far - prev.far) * 0.3)
            } else { range = target }
        } else {
            range = (settings.near, max(settings.far, settings.near + 0.1))
        }
        return DepthLiveFrame(grid: g, image: DepthColor.image(g, style: settings.style, near: range.near, far: range.far),
                              near: range.near, far: range.far, stats: g.stats, center: g.value(atNormalizedX: 0.5, y: 0.5))
    }
}

// MARK: - Export bundle

struct DepthExportResult: Equatable {
    var folder: URL
    var files: [URL]
    var summary: String
}

enum DepthExporter {
    static var rootDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("DepthExports", isDirectory: true)
    }

    /// Writes the full bundle for one depth map:
    ///   `<label>_depth16_mm.png`   16-bit grayscale PNG, millimeters, 0 = no measurement
    ///   `<label>_depth_f32_m.bin`  raw float32 little-endian, meters
    ///   `<label>_depth_color.png`  false-colour visualization
    ///   `<label>_pointcloud.ply`   point cloud (when the device supplied intrinsics)
    ///   `<label>_depth.json`       units, accuracy, intrinsics, orientation, stats
    ///   `<label>_photo.<ext>`      the photo with its embedded depth auxiliary data (photo exports)
    static func export(_ grid: DepthGrid, rgb: [UInt8]?, photoData: Data?, photoExtension: String = "heic",
                       label: String, style: DepthStyle = .heat, root: URL = rootDirectory) throws -> DepthExportResult {
        let fm = FileManager.default
        let folder = root.appendingPathComponent(label, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        func write(_ data: Data, _ name: String) throws {
            let url = folder.appendingPathComponent("\(label)_\(name)")
            try data.write(to: url, options: .atomic)
            files.append(url)
        }
        guard let png = DepthEncode.png16Millimeters(grid) else {
            throw NSError(domain: "DepthExport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not encode the 16-bit depth PNG"])
        }
        try write(png, "depth16_mm.png")
        try write(DepthEncode.float32Meters(grid), "depth_f32_m.bin")
        let range = DepthColor.autoRange(grid)
        if let img = DepthColor.image(grid, style: style, near: range.near, far: range.far), let colorPNG = DepthEncode.pngData(img) {
            try write(colorPNG, "depth_color.png")
        }
        var plyNote = "not written: this camera supplied no calibration data"
        if let ply = DepthEncode.plyPointCloud(grid, rgb: rgb) {
            try write(ply, "pointcloud.ply")
            plyNote = rgb == nil ? "uncoloured" : "coloured from the photo"
        }
        if let photoData { try write(photoData, "photo.\(photoExtension)") }
        let json = metadata(grid, label: label, files: files.map(\.lastPathComponent), plyNote: plyNote, hasPhoto: photoData != nil)
        try write(Data(TBJSON.string(json).utf8), "depth.json")
        prune(root: root, keeping: 8)
        let s = grid.stats
        let summary = String(format: "%d×%d · %@ · %.2f–%.2f m · %.0f%% valid · %d files", grid.width, grid.height, grid.source,
                             s.minM, s.maxM, s.validFraction * 100, files.count)
        return DepthExportResult(folder: folder, files: files, summary: summary)
    }

    static func metadata(_ g: DepthGrid, label: String, files: [String], plyNote: String, hasPhoto: Bool) -> [String: Any] {
        let s = g.stats
        var m: [String: Any] = [
            "format": "all-sensors-depth-export/1",
            "label": label,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "source": g.source,
            "width": g.width, "height": g.height,
            "originalMapType": g.sourceType,
            "convertedFromDisparity": g.wasDisparity,
            "accuracy": g.accuracy,
            "accuracyMeaning": g.accuracy == "absolute"
                ? "values are real-world distances"
                : "values are only reliable relative to each other (ordering), not as physical distance",
            "filtered": g.filtered,
            "filteredMeaning": g.filtered
                ? "invalid pixels were hole-filled by the system; fine for effects, less suited to computer vision"
                : "unfiltered: holes are present and exported as 0 (no measurement)",
            "invalidPixelValue": 0,
            "exifOrientationApplied": g.orientation,
            "orientationMeaning": "maps and intrinsics are rotated/mirrored to match the upright photo (EXIF orientation shown)",
            "units": ["depth16_mm.png": "millimeters, 16-bit big-endian grayscale", "depth_f32_m.bin": "meters, float32 little-endian, row-major"],
            "pointCloud": ["file": "pointcloud.ply", "status": plyNote, "frame": "+x right, +y down, +z forward (OpenCV), meters"],
            "stats": ["minMeters": s.minM, "maxMeters": s.maxM, "meanMeters": s.meanM,
                      "validFraction": s.validFraction, "validPixels": s.validCount],
            "files": files,
            "containsPhoto": hasPhoto,
        ]
        if let q = g.qualityHigh { m["quality"] = q ? "high" : "low" }
        if let k = g.intrinsics {
            m["intrinsics"] = ["fx": k.fx, "fy": k.fy, "cx": k.cx, "cy": k.cy,
                               "unit": "pixels at the exported map size, origin top-left"]
        }
        if let r = g.intrinsicsReference { m["intrinsicsReferenceDimensions"] = [Double(r.width), Double(r.height)] }
        return m
    }

    /// Keeps the newest `keeping` export folders.
    static func prune(root: URL, keeping: Int) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let sorted = items.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for url in sorted.dropFirst(keeping) { try? fm.removeItem(at: url) }
    }

    static func label(prefix: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return "\(prefix)_\(f.string(from: date))"
    }
}

// MARK: - Synthetic scene (simulator / UI tests)

enum DepthDemo {
    /// A tilted floor, a back wall, and a sphere at ~0.8 m with a few holes — exercises every code path.
    static func grid(width: Int = 160, height: Int = 120, phase: Double = 0) -> DepthGrid {
        var m = [Float](repeating: 0, count: width * height)
        let cx = Double(width) * (0.5 + 0.18 * sin(phase)), cy = Double(height) * 0.5, r = Double(height) * 0.28
        for y in 0..<height {
            for x in 0..<width {
                var z = 3.2 - 1.6 * Double(y) / Double(height)                 // wall → floor ramp
                let dx = Double(x) - cx, dy = Double(y) - cy
                let d2 = dx * dx + dy * dy
                if d2 < r * r { z = 0.8 - 0.25 * sqrt(1 - d2 / (r * r)) }        // sphere bulging toward the camera
                if (x / 9 + y / 9) % 23 == 0 { z = 0 }                           // sensor holes
                m[y * width + x] = Float(z)
            }
        }
        var g = DepthGrid(width: width, height: height, meters: m)
        g.sourceType = "DepthFloat32"; g.accuracy = "absolute"; g.filtered = false; g.qualityHigh = true
        g.source = "Synthetic demo"
        let f = Double(width) * 1.2
        g.intrinsics = DepthIntrinsics(fx: f, fy: f, cx: Double(width) / 2, cy: Double(height) / 2)
        g.intrinsicsReference = CGSize(width: width, height: height)
        return g
    }

    static func rgb(width: Int, height: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 3)
        for y in 0..<height { for x in 0..<width {
            let o = (y * width + x) * 3
            out[o] = UInt8(255 * x / max(1, width - 1)); out[o + 1] = UInt8(255 * y / max(1, height - 1)); out[o + 2] = 128
        } }
        return out
    }
}

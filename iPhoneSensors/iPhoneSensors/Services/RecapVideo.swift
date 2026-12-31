import AVFoundation
import SwiftUI

/// Writes the recap to an MP4 on this device. Frames come from `RecapFrame`,
/// the view the preview shows. No network, and no sound track.
@MainActor
enum RecapVideo {
    enum Failure: Error { case cannotStart, cannotDraw, cannotWrite }
    static let framesPerSecond: Int32 = 30

    static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Recap", isDirectory: true) }

    /// Removes finished videos: they show health figures and should not linger.
    static func clean() { try? FileManager.default.removeItem(at: folder) }

    static func image(_ frame: RecapFrame) -> CGImage? {
        let renderer = ImageRenderer(content: frame)
        renderer.proposedSize = ProposedViewSize(frame.size)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.cgImage
    }

    static func write(size: CGSize, duration: Double, name: String, frame: (Double) -> RecapFrame, progress: (Double) -> Void) async throws -> URL {
        clean()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name).appendingPathExtension("mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let width = Int(size.width), height = Int(size.height)
        // The frames are sRGB. Marked as BT.709 they play back a little too light,
        // which is all iOS 17 can do.
        let curve: String
        if #available(iOS 18, macOS 15, *) { curve = AVVideoTransferFunction_IEC_sRGB } else { curve = AVVideoTransferFunction_ITU_R_709_2 }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: curve,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw Failure.cannotStart }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.cannotStart }
        writer.startSession(atSourceTime: .zero)
        var finished = false
        defer { if !finished { writer.cancelWriting(); clean() } }

        let count = max(1, Int((duration * Double(framesPerSecond)).rounded()))
        for index in 0..<count {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure.cannotWrite }
                try await Task.sleep(for: .milliseconds(4))
            }
            try autoreleasepool {
                guard let pool = adaptor.pixelBufferPool, let picture = image(frame(Double(index) / Double(framesPerSecond))) else { throw Failure.cannotDraw }
                var made: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
                guard let buffer = made else { throw Failure.cannotDraw }
                CVPixelBufferLockBaseAddress(buffer, [])
                defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { throw Failure.cannotDraw }
                context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: framesPerSecond)) else {
                    throw writer.error ?? Failure.cannotWrite
                }
            }
            if index.isMultiple(of: 6) { progress(Double(index) / Double(count)); await Task.yield() }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.cannotWrite }
        finished = true
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
        progress(1)
        return url
    }
}

/// Everything needed to draw one recap: built once, then asked for frames.
struct RecapFilm {
    let pages: [RecapPage]
    let timeline: RecapTimeline
    let look: RecapStyle
    let palette: RecapStyle.Palette
    let font: RecapFont
    let language: AppLanguage
    let size: CGSize

    func frame(at time: Double) -> RecapFrame {
        RecapFrame(pages: pages, timeline: timeline, look: look, palette: palette, font: font, language: language, size: size, time: time)
    }
}

extension RecapFilm {
    init?(_ story: RecapStory, _ settings: RecapSettings, isSample: Bool) {
        guard let look = settings.look, let palette = look.palettes.first(where: { $0.id == settings.palette }) ?? look.palettes.first else { return nil }
        let pages = story.pages(settings, isSample: isSample)
        // A font without this language's letters would be swapped by iOS anyway.
        let wanted = RecapFont.with(settings.font ?? look.font)
        self.init(pages: pages, timeline: RecapTimeline(pages, tempo: look.tempo), look: look, palette: palette,
                  font: wanted.covers(RecapText.sample(settings.appLanguage)) ? wanted : RecapFont.with("system"),
                  language: settings.appLanguage, size: settings.shape.size)
    }
}

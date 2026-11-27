import AVFoundation
import CoreVideo
import UIKit

enum VideoExportError: LocalizedError {
    case setup, writer(String), cancelled, diskFull
    var errorDescription: String? {
        switch self {
        case .setup: String(localized: "The video couldn't be prepared.")
        case .writer(let m): m
        case .cancelled: String(localized: "Export cancelled.")
        case .diskFull: String(localized: "There isn't enough free space to export the video.")
        }
    }
}

/// Silent H.264 portrait writer. Frames are streamed with monotonic presentation times.
struct VideoWriter {
    var size = ShareLayout.videoSize
    var fps: Int32 = 30

    /// `draw` renders one frame for a time in seconds into the current UIKit context (top-left origin).
    func write(duration: Double, to url: URL, progress: @escaping @Sendable (Double) -> Void,
               draw: (Double, CGRect) -> Void) throws {
        TempFiles.remove(url)
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: url, fileType: .mp4) } catch { throw VideoExportError.setup }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000,
                                             AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw VideoExportError.setup }
        writer.add(input)
        guard writer.startWriting() else { throw mapped(writer.error) }
        writer.startSession(atSourceTime: .zero)

        let total = Int((duration * Double(fps)).rounded())
        for index in 0..<total {
            if Task.isCancelled {
                writer.cancelWriting(); TempFiles.remove(url); throw VideoExportError.cancelled
            }
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed { throw mapped(writer.error) }
                Thread.sleep(forTimeInterval: 0.005)
            }
            guard let pool = adaptor.pixelBufferPool else { throw mapped(writer.error) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw VideoExportError.setup }
            render(buffer) { rect in draw(Double(index) / Double(fps), rect) }
            let time = CMTime(value: CMTimeValue(index), timescale: fps)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                writer.cancelWriting(); TempFiles.remove(url); throw mapped(writer.error)
            }
            progress(Double(index + 1) / Double(total))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { TempFiles.remove(url); throw mapped(writer.error) }
    }

    private func render(_ buffer: CVPixelBuffer, _ body: (CGRect) -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        // UIKit drawing expects a top-left origin.
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        body(CGRect(origin: .zero, size: size))
        UIGraphicsPopContext()
    }

    private func mapped(_ error: Error?) -> VideoExportError {
        if let e = error as NSError?, e.code == NSFileWriteOutOfSpaceError || e.code == -11807 { return .diskFull }
        return .writer(error?.localizedDescription ?? String(localized: "The video couldn't be written."))
    }
}

/// Verify an exported clip: dimensions, duration and that a final frame decodes.
enum ClipVerifier {
    struct Report: Equatable { let size: CGSize; let duration: Double; let hasFinalFrame: Bool }
    static func inspect(_ url: URL) async -> Report? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let duration = try? await asset.load(.duration) else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let last = CMTimeSubtract(duration, CMTime(value: 1, timescale: 30))
        let frame = try? await generator.image(at: last).image
        return Report(size: size, duration: duration.seconds, hasFinalFrame: frame != nil)
    }
}

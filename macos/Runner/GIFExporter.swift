import AVFoundation
import Foundation
import ImageIO

enum GIFExporter {
    enum Format {
        case gif, apng

        var label: String { self == .gif ? "GIF" : "APNG" }

        var kind: RecordingExport { self == .gif ? .gif : .apng }

        var pathKey: String { self == .gif ? "gifPath" : "apngPath" }
    }

    struct Options {
        let framesPerSecond: Int
        let maximumWidth: Int?

        init(framesPerSecond: Int = 10, maximumWidth: Int? = nil) {
            self.framesPerSecond = framesPerSecond
            self.maximumWidth = maximumWidth
        }

        func validate(duration: Double, sourceWidth: Int) throws -> Int {
            guard duration.isFinite, duration > 0, sourceWidth > 0,
                  (1...30).contains(framesPerSecond), maximumWidth.map({ $0 > 0 }) ?? true else {
                throw ExportError(message: "GIF/APNG帧率须为1–30，最大宽度须为正整数或不限制。")
            }
            let count = max(1, ceil(duration * Double(framesPerSecond) - 1e-9))
            guard count.isFinite, count <= 1800 else {
                throw ExportError(message: "GIF/APNG最多1800帧，请在截图设置中降低帧率、缩短录制时长或裁剪。")
            }
            return Int(count)
        }
    }

    struct ExportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func metadata(_ url: URL) async throws -> (duration: Double, width: Int, height: Int) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0,
              let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError(message: "录制文件没有可读取的视频画面。")
        }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        let width = Int(abs(rect.width).rounded())
        let height = Int(abs(rect.height).rounded())
        guard width > 0, height > 0 else { throw ExportError(message: "视频尺寸无效。") }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        _ = try await generator.image(at: .zero)
        return (duration, width, height)
    }

    static func export(source: URL, destination: URL, options: Options, format: Format = .gif,
                       range: CMTimeRange? = nil, progress: @escaping (Double) -> Void) async throws -> Int {
        let info = try await metadata(source)
        let duration = range?.duration.seconds ?? info.duration
        let count = try options.validate(duration: duration, sourceWidth: info.width)
        let outputWidth = min(info.width, options.maximumWidth ?? info.width)
        let outputHeight = max(1, Int((Double(info.height) * Double(outputWidth) / Double(info.width)).rounded()))
        guard outputWidth * outputHeight <= 33_554_432,
              !FileManager.default.fileExists(atPath: destination.path) else {
            throw ExportError(message: "\(format.label)尺寸超过33554432像素，或临时输出已存在。")
        }
        var removeIncompleteFile = false
        defer { if removeIncompleteFile { try? FileManager.default.removeItem(at: destination) } }
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError(message: "录制文件没有可读取的视频画面。")
        }

        func readFrames(_ visit: (Int, CVPixelBuffer) throws -> Void) throws {
            try sampleFrames(asset: asset, track: track, range: range, width: outputWidth, height: outputHeight,
                             count: count, fps: options.framesPerSecond, visit: visit)
        }

        func delay(_ index: Int) -> Int {
            let fps = Double(options.framesPerSecond)
            let offset = Double(index) / fps
            let next = min(duration, Double(index + 1) / fps)
            return max(1, Int(round(next * 100) - round(offset * 100)))
        }

        switch format {
        case .gif:
            try GIFEncoder.encode(width: outputWidth, height: outputHeight, frameCount: count, delay: delay,
                                  destination: destination, progress: progress, frames: readFrames)
        case .apng:
            try APNGEncoder.encode(width: outputWidth, height: outputHeight, frameCount: count, delay: delay,
                                   destination: destination, progress: progress, frames: readFrames)
        }
        removeIncompleteFile = true
        guard let decoded = CGImageSourceCreateWithURL(destination as CFURL, nil),
              CGImageSourceGetCount(decoded) == count,
              CGImageSourceCreateImageAtIndex(decoded, count - 1, nil) != nil else {
            throw ExportError(message: "\(format.label)编码或文件校验失败，未发布结果。")
        }
        try Task.checkCancellation()
        removeIncompleteFile = false
        return count
    }

    private static func sampleFrames(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange?, width: Int, height: Int,
                                     count: Int, fps: Int, visit: (Int, CVPixelBuffer) throws -> Void) throws {
        let start = range?.start.seconds ?? 0
        let reader = try AVAssetReader(asset: asset)
        if let range { reader.timeRange = range }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw ExportError(message: reader.error?.localizedDescription ?? "无法读取录制视频。")
        }
        defer { reader.cancelReading() }
        var index = 0
        var shown: CVPixelBuffer?
        func append(_ frame: CVPixelBuffer) throws {
            try Task.checkCancellation()
            try autoreleasepool { try visit(index, frame) }
            index += 1
        }
        func sampleTime(_ index: Int) -> CMTime {
            CMTime(seconds: start + Double(index) / Double(fps), preferredTimescale: 60000)
        }
        while index < count, let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let frame = CMSampleBufferGetImageBuffer(sample) else { continue }
            let presentation = CMSampleBufferGetPresentationTimeStamp(sample)
            if let shown {
                while index < count, sampleTime(index) < presentation { try append(shown) }
            }
            shown = frame
        }
        guard index == count || reader.status == .completed else {
            throw ExportError(message: reader.error?.localizedDescription ?? "读取录制视频失败。")
        }
        guard let last = shown else { throw ExportError(message: "所选区间没有视频画面。") }
        while index < count { try append(last) }
    }
}

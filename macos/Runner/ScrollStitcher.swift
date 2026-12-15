import CoreGraphics
import FlutterMacOS
import Foundation

final class ScrollStitcher {
    struct Edges {
        let top: Int
        let bottom: Int
        let automatic: Bool
    }

    struct Failure: LocalizedError {
        let message: String
        var recoverable = false
        var errorDescription: String? { message }
    }

    struct Decision {
        let frames: Int
        let height: Int
        let advance: Int
        let top: Int
        let bottom: Int
        let overlap: Int
        let shiftRatio: Double
        let mismatch: String?
        let action: ScrollAction
        let step: Double
        let presses: Int

        init(_ reply: Any?) throws {
            guard let map = reply as? [String: Any] else {
                throw Failure(message: (reply as? FlutterError)?.message ?? "长截图分析未返回结果。")
            }
            if let error = map["error"] as? String { throw Failure(message: error) }
            guard let frames = map["frames"] as? Int, let height = map["height"] as? Int,
                  let advance = map["advance"] as? Int, let top = map["top"] as? Int,
                  let bottom = map["bottom"] as? Int, let overlap = map["overlap"] as? Int,
                  let shiftRatio = map["shiftRatio"] as? Double,
                  let raw = map["action"] as? String, let action = ScrollAction(rawValue: raw) else {
                throw Failure(message: "长截图分析结果格式无效。")
            }
            self.frames = frames
            self.height = height
            self.advance = advance
            self.top = top
            self.bottom = bottom
            self.overlap = overlap
            self.shiftRatio = shiftRatio
            mismatch = map["mismatch"] as? String
            self.action = action
            step = map["step"] as? Double ?? 0
            presses = map["presses"] as? Int ?? 0
        }
    }

    private let requested: Edges
    private let id = UUID().uuidString
    private var edges: Edges?
    private var first: CGImage?
    private var previous: CGImage?
    private var strips: [CGImage] = []
    private var overlap = 0
    private(set) var acceptedFrames = 0
    private(set) var height = 0
    private(set) var lastShiftRatio = 0.0

    init(edges: Edges) { requested = edges }

    func request(_ image: CGImage, width: Int, height: Int, driver: ScrollDriver, restart: Bool, atBottom: Bool) throws -> [String: Any] {
        guard image.width == width, image.height == height else {
            throw Failure(message: "捕获尺寸或显示倍率发生变化，请重新框选。")
        }
        let inset = max(1, width / 20)
        let step = max(1, (width - inset * 2) / 32)
        let columns = stride(from: inset, to: width - inset, by: step)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { throw Failure(message: "无法读取截图像素。") }
        var samples = [UInt8]()
        samples.reserveCapacity(columns.underestimatedCount * height * 3)
        for y in 0..<height {
            for x in columns {
                let offset = (y * width + x) * 4
                samples.append(rgba[offset])
                samples.append(rgba[offset + 1])
                samples.append(rgba[offset + 2])
            }
        }
        return ["id": id, "width": width, "height": height, "top": requested.top, "bottom": requested.bottom,
                "automatic": requested.automatic, "samples": FlutterStandardTypedData(bytes: Data(samples)),
                "probe": FlutterStandardTypedData(bytes: try Self.probe(image)),
                "time": Int(ProcessInfo.processInfo.systemUptime * 1000),
                "driver": driver.rawValue, "restart": restart, "atBottom": atBottom]
    }

    @discardableResult
    func append(_ image: CGImage, decision: Decision) throws -> Bool {
        if let mismatch = decision.mismatch { throw Failure(message: mismatch, recoverable: true) }
        guard decision.frames > acceptedFrames else { return false }
        if let first {
            let body = image.height - decision.top - decision.bottom
            let initial = edges == nil ? try copyStrip(first, y: decision.top, height: body) : nil
            let extra = try copyStrip(image, y: image.height - decision.bottom - decision.advance, height: decision.advance)
            if let initial { strips.append(initial) }
            strips.append(extra)
            edges = Edges(top: decision.top, bottom: decision.bottom, automatic: requested.automatic)
        } else {
            first = image
        }
        previous = image
        overlap = decision.overlap
        acceptedFrames = decision.frames
        height = decision.height
        lastShiftRatio = decision.shiftRatio
        return decision.advance > 0
    }

    func finish() throws -> (png: Data, width: Int, height: Int, frames: Int) {
        guard let first, let last = previous else { throw Failure(message: "还没有捕获到图像。") }
        let image: CGImage
        if let edges {
            let width = first.width
            guard let context = CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw Failure(message: "无法分配长图内存，请缩短捕获范围。")
            }
            var pieces: [CGImage] = []
            if edges.top > 0 { pieces.append(try copyStrip(first, y: 0, height: edges.top)) }
            pieces.append(contentsOf: strips)
            if edges.bottom > 0 { pieces.append(try copyStrip(last, y: last.height - edges.bottom, height: edges.bottom)) }
            var y = 0
            context.interpolationQuality = .none
            for piece in pieces {
                context.draw(piece, in: CGRect(x: 0, y: height - y - piece.height, width: width, height: piece.height))
                y += piece.height
            }
            guard let result = context.makeImage() else { throw Failure(message: "无法合成长图。") }
            image = result
        } else { image = first }
        return (try PNGEncoding.data(image), image.width, image.height, acceptedFrames)
    }

    struct Preview {
        let image: CGImage
        let target: CGRect?
    }

    func preview(width: Int, maxHeight: Int, markTarget: Bool) -> Preview? {
        guard let first, let last = previous, width > 0, maxHeight > 0 else { return nil }
        let imageWidth = first.width
        let scale = min(1, Double(width) / Double(imageWidth))
        let outputWidth = max(1, Int((Double(imageWidth) * scale).rounded()))
        let rows = min(height, Int((Double(maxHeight) / scale).rounded(.down)))
        let outputHeight = max(1, min(maxHeight, Int((Double(rows) * scale).rounded())))
        var pieces: [CGImage] = []
        if let edges {
            if edges.top > 0, let top = first.cropping(to: CGRect(x: 0, y: 0, width: imageWidth, height: edges.top)) {
                pieces.append(top)
            }
            pieces.append(contentsOf: strips)
            if edges.bottom > 0, let bottom = last.cropping(
                to: CGRect(x: 0, y: last.height - edges.bottom, width: imageWidth, height: edges.bottom)) {
                pieces.append(bottom)
            }
        } else { pieces = [first] }
        guard let context = CGContext(data: nil, width: outputWidth, height: outputHeight, bitsPerComponent: 8,
            bytesPerRow: outputWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        var bottom = 0.0
        for piece in pieces.reversed() {
            let pieceHeight = Double(piece.height) * scale
            context.draw(piece, in: CGRect(x: 0, y: bottom, width: Double(outputWidth), height: pieceHeight))
            bottom += pieceHeight
            if bottom >= Double(outputHeight) { break }
        }
        guard let image = context.makeImage() else { return nil }
        var target: CGRect?
        if markTarget {
            let fixed = edges ?? Edges(top: 0, bottom: 0, automatic: requested.automatic)
            let fromBottom = Double(fixed.bottom + overlap) * scale
            target = CGRect(x: 0, y: Double(outputHeight) - fromBottom, width: Double(outputWidth),
                            height: Double(overlap) * scale)
                .intersection(CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
        }
        return Preview(image: image, target: target)
    }

    func confirmedFrame() throws -> (png: Data, width: Int, height: Int, frames: Int) {
        guard let first else { throw Failure(message: "还没有捕获到图像。") }
        return (try PNGEncoding.data(first), first.width, first.height, acceptedFrames)
    }

    private func copyStrip(_ image: CGImage, y: Int, height: Int) throws -> CGImage {
        guard let crop = image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: height)),
              let context = CGContext(data: nil, width: image.width, height: height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(message: "无法保存长图条带。")
        }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: image.width, height: height))
        guard let result = context.makeImage() else { throw Failure(message: "无法保存长图条带。") }
        return result
    }

    private static func probe(_ image: CGImage) throws -> Data {
        let (width, height) = (32, 64)
        let inset = max(1, image.width / 20)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let body = image.cropping(to: CGRect(x: inset, y: 0, width: image.width - inset * 2, height: image.height)),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                      bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(body, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { throw Failure(message: "无法读取截图像素。") }
        return Data(stride(from: 0, to: rgba.count, by: 4).flatMap { [rgba[$0], rgba[$0 + 1], rgba[$0 + 2]] })
    }
}

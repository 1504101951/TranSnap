import CoreVideo
import ImageIO
import XCTest
import zlib

@testable import TranSnap

final class APNGEncoderTests: XCTestCase {
    private func destination() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        addTeardownBlock { if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
        return url
    }

    private static func buffer(_ pixels: [UInt32], width: Int, height: Int, space: CGColorSpace? = nil) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let options = [kCVPixelBufferBytesPerRowAlignmentKey: 64] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, options, &created), kCVReturnSuccess)
        let frame = try XCTUnwrap(created)
        if let space { CVBufferSetAttachment(frame, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate) }
        XCTAssertEqual(CVPixelBufferLockBaseAddress(frame, []), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(frame))
        let stride = CVPixelBufferGetBytesPerRow(frame)
        pixels.withUnsafeBytes { source in
            for y in 0..<height {
                memcpy(base + y * stride, source.baseAddress! + y * width * 4, width * 4)
            }
        }
        return frame
    }

    private func encode(_ frames: [[UInt32]], width: Int, height: Int, delays: [Int], space: CGColorSpace? = nil) throws -> URL {
        let url = destination()
        try APNGEncoder.encode(width: width, height: height, frameCount: frames.count, delay: { delays[$0] },
                               destination: url, progress: { _ in }) { visit in
            for (index, pixels) in frames.enumerated() {
                try visit(index, Self.buffer(pixels, width: width, height: height, space: space))
            }
        }
        return url
    }

    private func assertPixels(_ frames: [[UInt32]], at url: URL, width: Int, height: Int, space: CGColorSpace? = nil) throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let colorSpace = try XCTUnwrap(space ?? CGColorSpace(name: CGColorSpace.sRGB))
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        XCTAssertEqual(CGImageSourceGetCount(source), frames.count)
        for (index, expected) in frames.enumerated() {
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            XCTAssertEqual([image.width, image.height], [width, height])
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                  bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo))
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let decoded = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt32.self)
            for y in 0..<height {
                let start = y * context.bytesPerRow / 4
                if let x = (0..<width).first(where: { decoded[start + $0] != expected[y * width + $0] }) {
                    XCTFail("第\(index)帧的(\(x), \(y))像素为\(decoded[start + x])，期望\(expected[y * width + x])")
                    return
                }
            }
        }
    }

    private func chunks(_ url: URL) throws -> [(type: String, data: Data)] {
        let bytes = try Data(contentsOf: url)
        var chunks: [(String, Data)] = []
        var position = 8
        while bytes.count - position >= 12 {
            let size = word(bytes, at: position)
            guard size <= bytes.count - position - 12 else { throw CocoaError(.fileReadCorruptFile) }
            let type = String(decoding: bytes[position + 4..<position + 8], as: UTF8.self)
            let data = Data(bytes[position + 8..<position + 8 + size])
            chunks.append((type, data))
            position += size + 12
        }
        XCTAssertEqual(position, bytes.count)
        XCTAssertEqual(chunks.last?.0, "IEND")
        return chunks
    }

    private func word(_ bytes: Data, at position: Int) -> Int {
        bytes[position..<position + 4].reduce(0) { $0 << 8 | Int($1) }
    }

    private func inflate(_ bytes: Data, size: Int) throws -> [UInt8] {
        var inflated = [UInt8](repeating: 0, count: size)
        var written = uLong(size)
        let status = inflated.withUnsafeMutableBufferPointer { output in
            bytes.withUnsafeBytes { input in
                uncompress(output.baseAddress, &written, input.bindMemory(to: UInt8.self).baseAddress, uLong(input.count))
            }
        }
        XCTAssertEqual(status, Z_OK)
        XCTAssertEqual(written, uLong(size))
        return inflated
    }

    func testCompositesCornerUpdatesTransparentInteriorAndIdenticalFrame() throws {
        let width = 13, height = 9
        let base = [UInt32](repeating: 0xff1373bf, count: width * height)
        var corners = base
        corners[0] = 0xffd32f2f
        corners[corners.count - 1] = 0xff31a71f
        var inset = corners
        inset[3 * width + 4] = 0xff5b1fa7
        let frames = [base, corners, inset, inset]
        let delays = [3, 4, 3, 8]
        let url = try encode(frames, width: width, height: height, delays: delays)
        try assertPixels(frames, at: url, width: width, height: height)

        let parsed = try chunks(url)
        let controls = parsed.filter { $0.type == "fcTL" }.map(\.data)
        XCTAssertEqual(controls.map { frame in [12, 16, 4, 8].map { word(frame, at: $0) } },
                       [[0, 0, width, height], [0, 0, width, height], [4, 3, 1, 1], [0, 0, 1, 1]])
        XCTAssertEqual(controls.map { $0[25] }, [0, 1, 1, 1])
        let data = parsed.filter { $0.type == "fdAT" }.map(\.data)
        let firstDelta = try XCTUnwrap(data.first)
        let stride = 1 + width * 4
        let filteredDelta = try inflate(Data(firstDelta.dropFirst(4)), size: height * stride)
        XCTAssertEqual(Array(filteredDelta[4 * stride..<5 * stride]), [UInt8](repeating: 0, count: stride))
        let repeated = try XCTUnwrap(data.last)
        XCTAssertEqual(try inflate(Data(repeated.dropFirst(4)), size: 5), [0, 0, 0, 0, 0])
        XCTAssertEqual(parsed.filter { $0.type == "fcTL" || $0.type == "fdAT" }.map { word($0.data, at: 0) }, Array(0...6))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyProperties(source, nil) as? [CFString: Any])
        let png = try XCTUnwrap(properties[kCGImagePropertyPNGDictionary] as? [CFString: Any])
        XCTAssertEqual(png[kCGImagePropertyAPNGLoopCount] as? Int, 0)
        for (index, delay) in delays.enumerated() {
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            let png = try XCTUnwrap(properties[kCGImagePropertyPNGDictionary] as? [CFString: Any])
            let seconds = try XCTUnwrap(png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
            XCTAssertEqual(seconds, Double(delay) / 100, accuracy: 0.00001)
        }
    }

    func testChoosesEveryPNGFilterBySignedResidualScore() throws {
        let intensity: [[UInt32]] = [
            [141, 200, 64, 191, 226, 174],
            [99, 44, 113, 107, 189, 221],
            [175, 40, 128, 226, 185, 96],
            [82, 159, 240, 145, 57, 117],
            [8, 106, 216, 63, 161, 179],
        ]
        let width = 6, height = intensity.count
        let pixels = intensity.flatMap { $0.map { 0xff000000 | $0 * 0x00010101 } }
        let url = try encode([pixels], width: width, height: height, delays: [5])
        try assertPixels([pixels], at: url, width: width, height: height)
        let compressed = try XCTUnwrap(chunks(url).first { $0.type == "IDAT" }?.data)
        let stride = 1 + width * 4
        let filtered = try inflate(compressed, size: height * stride)
        XCTAssertEqual((0..<height).map { filtered[$0 * stride] }, [0, 1, 2, 3, 4])
    }

    func testFullScreenSolidFrameDecodesAndKeepsTheSourceColorProfile() throws {
        let width = 3024, height = 1964
        let pixels = [UInt32](repeating: 0xffde37a1, count: width * height)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let url = try encode([pixels], width: width, height: height, delays: [4], space: space)
        XCTAssertTrue(try chunks(url).contains { $0.type == "iCCP" })
        try assertPixels([pixels], at: url, width: width, height: height, space: space)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let png = try XCTUnwrap(properties[kCGImagePropertyPNGDictionary] as? [CFString: Any])
        let seconds = try XCTUnwrap(png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
        XCTAssertEqual(seconds, 0.04, accuracy: 0.00001)
    }

    func testProgressIsPerFrameAndDeltasPreserveChangesAcrossBatchesInOnePass() throws {
        let count = max(4, ProcessInfo.processInfo.activeProcessorCount * 2 + 1)
        let frames = (0..<count).map { [UInt32](repeating: $0.isMultiple(of: 2) ? 0xffffffff : 0xff000000, count: 4) }
        let url = destination()
        var progress = [Double](), passes = 0
        try APNGEncoder.encode(width: 2, height: 2, frameCount: count, delay: { _ in 4 }, destination: url,
                               progress: { progress.append($0) }) { visit in
            passes += 1
            for (index, pixels) in frames.enumerated() { try visit(index, Self.buffer(pixels, width: 2, height: 2)) }
        }
        XCTAssertEqual(passes, 1)
        XCTAssertEqual(progress, (0...count).map { Double($0) / Double(count) })
        try assertPixels(frames, at: url, width: 2, height: 2)
    }

    func testCancellationAfterWritingAFrameRemovesPartialAPNG() async throws {
        let url = destination()
        let task = Task {
            let frame = try Self.buffer([0xff000000], width: 1, height: 1)
            try APNGEncoder.encode(width: 1, height: 1, frameCount: 3, delay: { _ in 5 }, destination: url,
                                   progress: { value in
                if value > 0 && value < 1 {
                    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }) { visit in
                for index in 0..<3 { try visit(index, frame) }
            }
        }
        do {
            try await task.value
            XCTFail("取消后编码仍成功")
        } catch is CancellationError {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testNonOpaqueInputRemovesPartialAPNG() throws {
        let url = destination()
        XCTAssertThrowsError(try APNGEncoder.encode(width: 1, height: 1, frameCount: 2, delay: { _ in 5 },
                                                    destination: url, progress: { _ in }) { visit in
            try visit(0, Self.buffer([0xff000000], width: 1, height: 1))
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            try visit(1, Self.buffer([0x80000000], width: 1, height: 1))
        }) { error in
            XCTAssertEqual(error.localizedDescription, "APNG录屏导出需要不透明的视频画面。")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}

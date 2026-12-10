import CoreVideo
import ImageIO
import XCTest

@testable import TranSnap

final class GIFEncoderTests: XCTestCase {
    private func destination() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gif")
        addTeardownBlock { if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
        return url
    }

    private static func buffer(_ pixels: [UInt32], width: Int, height: Int) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let options = [kCVPixelBufferBytesPerRowAlignmentKey: 64] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, options, &created), kCVReturnSuccess)
        let frame = try XCTUnwrap(created)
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

    private func encode(_ frames: [[UInt32]], width: Int, height: Int, delays: [Int]) throws -> URL {
        let url = destination()
        try GIFEncoder.encode(width: width, height: height, frameCount: frames.count, delay: { delays[$0] },
                              destination: url, progress: { _ in }) { visit in
            for (index, pixels) in frames.enumerated() {
                try visit(index, Self.buffer(pixels, width: width, height: height))
            }
        }
        return url
    }

    private func assertPixels(_ frames: [[UInt32]], at url: URL, width: Int, height: Int) throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), frames.count)
        for (index, expected) in frames.enumerated() {
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            XCTAssertEqual([image.width, image.height], [width, height])
            let context = try ImageFixtures.bitmapContext(width: width, height: height, bitmapInfo: ImageFixtures.premultipliedFirstLittle)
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

    private struct Frame {
        let rect: [Int]
        let control: UInt8
        let delay: Int
        let transparentIndex: UInt8
        let codes: [UInt8]

        func indices() throws -> (pixels: [UInt8], widths: Set<Int>, fullClears: Int) {
            let initial = (0..<256).map { [UInt8($0)] } + [[], []]
            var dictionary = initial
            var previous = [UInt8](), pixels = [UInt8]()
            var widths = Set<Int>(), width = 9, bit = 0, fullClears = 0
            while bit + width <= codes.count * 8 {
                var code = 0
                for shift in 0..<width {
                    let position = bit + shift
                    code |= (Int(codes[position / 8]) >> (position % 8) & 1) << shift
                }
                widths.insert(width)
                bit += width
                if code == 257 { return (pixels, widths, fullClears) }
                if code == 256 {
                    if dictionary.count == 4096 { fullClears += 1 }
                    dictionary = initial
                    previous = []
                    width = 9
                    continue
                }
                let phrase: [UInt8]
                if code < dictionary.count {
                    phrase = dictionary[code]
                } else {
                    guard code == dictionary.count, let first = previous.first else { throw CocoaError(.fileReadCorruptFile) }
                    phrase = previous + [first]
                }
                if !previous.isEmpty, dictionary.count < 4096 {
                    dictionary.append(previous + [try XCTUnwrap(phrase.first)])
                    if dictionary.count == 1 << width && width < 12 { width += 1 }
                }
                pixels.append(contentsOf: phrase)
                previous = phrase
            }
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private func parse(_ url: URL) throws -> (palette: [UInt32], frames: [Frame]) {
        let bytes = [UInt8](try Data(contentsOf: url))
        var offset = 0
        func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count <= bytes.count - offset else { throw CocoaError(.fileReadCorruptFile) }
            defer { offset += count }
            return bytes[offset..<offset + count]
        }
        func byte() throws -> UInt8 { try take(1).first! }
        func word() throws -> Int {
            let low = try byte()
            return Int(low) | Int(try byte()) << 8
        }
        XCTAssertEqual(String(decoding: try take(6), as: UTF8.self), "GIF89a")
        _ = try take(4)
        XCTAssertEqual(try byte() & 0x87, 0x87)
        _ = try take(2)
        let palette: [UInt32] = try (0..<256).map { _ in
            let rgb = Array(try take(3))
            return 0xff000000 | UInt32(rgb[0]) << 16 | UInt32(rgb[1]) << 8 | UInt32(rgb[2])
        }
        XCTAssertEqual(Array(try take(3)), [0x21, 0xff, 11])
        XCTAssertEqual(String(decoding: try take(11), as: UTF8.self), "NETSCAPE2.0")
        XCTAssertEqual(Array(try take(5)), [3, 1, 0, 0, 0])
        var frames = [Frame]()
        while try byte() != 0x3b {
            XCTAssertEqual(bytes[offset - 1], 0x21)
            XCTAssertEqual(Array(try take(2)), [0xf9, 4])
            let control = try byte(), delay = try word(), transparent = try byte()
            XCTAssertEqual(Array(try take(2)), [0, 0x2c])
            let rect = try (0..<4).map { _ in try word() }
            XCTAssertEqual(try byte(), 0)
            XCTAssertEqual(try byte(), 8)
            var codes = [UInt8]()
            var size = Int(try byte())
            while size > 0 {
                codes.append(contentsOf: try take(size))
                size = Int(try byte())
            }
            frames.append(Frame(rect: rect, control: control, delay: delay, transparentIndex: transparent, codes: codes))
        }
        XCTAssertEqual(offset, bytes.count)
        return (palette, frames)
    }

    private static func tileColor(_ index: Int) -> UInt32 {
        let red = UInt32(index % 8 * 32), green = UInt32(index / 8 % 8 * 32), blue = UInt32(index / 64 * 64)
        return 0xff000000 | red << 16 | green << 8 | blue
    }

    func testRandomOpaquePaletteCrossesAllCodeWidthsAndClearsFullDictionary() throws {
        let width = 257, height = 256
        let colors = (0..<255).map(Self.tileColor)
        var random: UInt32 = 49017
        let pixels = (0..<width * height).map { position in
            random = random &* 1664525 &+ 1013904223
            let x = position % width, y = position / width
            let sample = x % 4 == 0 && y % 4 == 0
            let index = sample ? (y / 4 * 65 + x / 4) % 255 : Int(random >> 16) % 255
            return colors[index]
        }
        let url = try encode([pixels], width: width, height: height, delays: [10])
        try assertPixels([pixels], at: url, width: width, height: height)
        let file = try parse(url)
        XCTAssertEqual(Set(file.palette.prefix(255)), Set(colors))
        let decoded = try XCTUnwrap(file.frames.first).indices()
        XCTAssertEqual(decoded.widths, [9, 10, 11, 12])
        XCTAssertGreaterThanOrEqual(decoded.fullClears, 1)
        XCTAssertEqual(Set(decoded.pixels), Set((0..<255).map(UInt8.init)))
    }

    func testMoreThan255InputColorsNeverAssignAnOpaquePixelToTransparency() throws {
        let width = 128, height = 32
        let colors = (0..<256).map(Self.tileColor)
        let tiles = (0..<width * height).map { ($0 / width / 4) * 32 + $0 % width / 4 }
        let url = try encode([tiles.map { colors[$0] }], width: width, height: height, delays: [10])
        let file = try parse(url)
        let opaque = file.palette.prefix(255)
        XCTAssertEqual(Set(opaque).count, 255)
        let indices = try XCTUnwrap(file.frames.first).indices().pixels
        XCTAssertFalse(indices.contains(255))
        let expected = try colors.map { input in
            func distance(_ candidate: UInt32) -> Int {
                [0, 8, 16].reduce(0) { sum, shift in
                    let delta = Int(input >> shift & 255) - Int(candidate >> shift & 255)
                    return sum + delta * delta
                }
            }
            return try XCTUnwrap(opaque.min { distance($0) < distance($1) })
        }
        try assertPixels([tiles.map { expected[$0] }], at: url, width: width, height: height)
    }

    func testFullScreenSolidAndOppositeCornerChangesStayWithinImageIODecodingLimit() throws {
        let width = 3024, height = 1964
        let solid = [UInt32](repeating: 0xff000000, count: width * height)
        var corners = solid
        for y in 0..<4 {
            for x in 0..<4 {
                corners[y * width + x] = 0xffffffff
                corners[(height - 1 - y) * width + width - 1 - x] = 0xffffffff
            }
        }
        for frames in [[solid], [solid, corners]] {
            let url = try encode(frames, width: width, height: height, delays: [10, 10])
            let parsed = try parse(url)
            XCTAssertEqual(parsed.frames.count, frames.count)
            for frame in parsed.frames {
                XCTAssertEqual(frame.rect, [0, 0, width, height])
                XCTAssertLessThanOrEqual(frame.rect[2] * frame.rect[3], 1000 * frame.codes.count)
            }
            try assertPixels(frames, at: url, width: width, height: height)
        }
    }

    func testTransparentInteriorAndIdenticalFramePreservePixelsAndRoundedDelays() throws {
        let width = 13, height = 9
        let base = [UInt32](repeating: 0xff0000ff, count: width * height)
        var changed = base
        changed[4 * width + 1] = 0xffff0000
        changed[6 * width + 5] = 0xffff0000
        let frames = [base, changed, changed]
        let url = try encode(frames, width: width, height: height, delays: [3, 4, 3])
        try assertPixels(frames, at: url, width: width, height: height)
        let file = try parse(url)
        XCTAssertEqual(file.frames.map(\.rect), [[0, 0, 13, 9], [1, 4, 5, 3], [0, 0, 1, 1]])
        XCTAssertEqual(file.frames.map(\.delay), [3, 4, 3])
        XCTAssertEqual(Double(file.frames.map(\.delay).reduce(0, +)) / 100, 3.0 / 30, accuracy: 0.011)
        XCTAssertEqual(file.frames.map(\.control), [4, 5, 5])
        XCTAssertEqual(file.frames.dropFirst().map(\.transparentIndex), [255, 255])
        guard file.frames.count == 3 else { return XCTFail("期望三帧") }
        let red = UInt8(try XCTUnwrap(file.palette.firstIndex(of: 0xffff0000)))
        XCTAssertEqual(try file.frames[1].indices().pixels, [red] + Array(repeating: 255, count: 13) + [red])
        XCTAssertEqual(try file.frames[2].indices().pixels, [255])
    }

    func testProgressCoversTwoPassesAndPreservesChangesAcrossBatches() throws {
        let count = max(4, ProcessInfo.processInfo.activeProcessorCount * 2 + 1)
        let frames = (0..<count).map { [UInt32](repeating: $0.isMultiple(of: 2) ? 0xffffffff : 0xff000000, count: 4) }
        let url = destination()
        var progress = [Double](), passStarts = [Double]()
        try GIFEncoder.encode(width: 2, height: 2, frameCount: count, delay: { _ in 4 }, destination: url,
                              progress: { progress.append($0) }) { visit in
            passStarts.append(try XCTUnwrap(progress.last))
            for (index, pixels) in frames.enumerated() { try visit(index, Self.buffer(pixels, width: 2, height: 2)) }
        }
        XCTAssertEqual(passStarts, [0, 0.5])
        XCTAssertEqual(progress, progress.sorted())
        XCTAssertEqual(progress.last, 1)
        try assertPixels(frames, at: url, width: 2, height: 2)
    }

    func testCancellationAfterWritingAFrameRemovesPartialGIF() async throws {
        let url = destination()
        let task = Task {
            let frame = try Self.buffer([0xff000000], width: 1, height: 1)
            try GIFEncoder.encode(width: 1, height: 1, frameCount: 3, delay: { _ in 5 }, destination: url,
                                  progress: { value in
                if value > 0.5 && value < 1 {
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
}

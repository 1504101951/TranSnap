import CoreGraphics
import CoreVideo
import Foundation
import Synchronization
import zlib

enum APNGEncoder {
    private static let compressionLevel: Int32 = 1

    static func encode(width: Int, height: Int, frameCount: Int, delay: (Int) -> Int, destination: URL,
                       progress: (Double) -> Void,
                       frames: @escaping ((Int, CVPixelBuffer) throws -> Void) throws -> Void) throws {
        guard width > 0, height > 0, width <= 33_554_432 / height,
              (1...Int(Int32.max)).contains(frameCount) else {
            throw EncodingError.invalidInput
        }
        progress(0)
        try Task.checkCancellation()
        try Data().write(to: destination, options: .withoutOverwriting)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: destination) } }
        let file = try FileHandle(forWritingTo: destination)
        defer { if !completed { try? file.close() } }

        let cores = ProcessInfo.processInfo.activeProcessorCount
        let batchSize = max(1, min(cores, 96 * 1024 * 1024 / (width * height * 4)))
        var batch = [[UInt32]](), previous: [UInt32]?
        var sequence: UInt32 = 0
        var received = 0
        try frames { index, frame in
            try Task.checkCancellation()
            guard index == received, index < frameCount else { throw EncodingError.invalidInput }
            batch.append(try copyPixels(frame, width: width, height: height))
            if index == 0 {
                try writeHeader(to: file, width: width, height: height, frameCount: frameCount,
                                colorSpace: CVImageBufferGetColorSpace(frame)?.takeUnretainedValue())
            }
            received += 1
            guard batch.count == batchSize || received == frameCount else { return }
            let first = received - batch.count
            let packets = try prepare(batch, previous: previous, width: width, height: height)
            previous = batch.last
            batch.removeAll(keepingCapacity: true)
            for (offset, packet) in packets.enumerated() {
                try Task.checkCancellation()
                let frameIndex = first + offset
                guard let frameDelay = UInt16(exactly: delay(frameIndex)) else { throw EncodingError.invalidInput }
                try packet.write(to: file, sequence: &sequence, first: frameIndex == 0, delay: frameDelay)
                progress(Double(frameIndex + 1) / Double(frameCount))
            }
        }
        guard received == frameCount else { throw EncodingError.invalidInput }
        try Task.checkCancellation()
        try writeChunk("IEND", to: file)
        try file.close()
        try Task.checkCancellation()
        completed = true
    }

    private enum EncodingError: LocalizedError {
        case invalidInput
        case nonOpaque
        case compression

        var errorDescription: String? {
            switch self {
            case .invalidInput: "APNG输入帧的尺寸、格式、序号、帧数或延时无效。"
            case .nonOpaque: "APNG录屏导出需要不透明的视频画面。"
            case .compression: "APNG压缩失败，未发布结果。"
            }
        }
    }

    private struct Region {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    private struct Packet {
        let region: Region
        let compressed: Data

        func write(to file: FileHandle, sequence: inout UInt32, first: Bool, delay: UInt16) throws {
            var control = Data()
            for value in [sequence, UInt32(region.width), UInt32(region.height), UInt32(region.x), UInt32(region.y)] {
                appendBigEndian(value, to: &control)
            }
            appendBigEndian(delay, to: &control)
            appendBigEndian(UInt16(100), to: &control)
            control.append(contentsOf: [0, first ? 0 : 1])
            try writeChunk("fcTL", control, to: file)
            sequence += 1
            if first {
                try writeChunk("IDAT", compressed, to: file)
            } else {
                var prefix = Data()
                appendBigEndian(sequence, to: &prefix)
                try writeChunk("fdAT", compressed, prefix: prefix, to: file)
                sequence += 1
            }
        }
    }

    private static func copyPixels(_ frame: CVPixelBuffer, width: Int, height: Int) throws -> [UInt32] {
        guard CVPixelBufferGetWidth(frame) == width, CVPixelBufferGetHeight(frame) == height,
              CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else {
            throw EncodingError.invalidInput
        }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(frame) else { throw EncodingError.invalidInput }
        let stride = CVPixelBufferGetBytesPerRow(frame)
        let pixels = [UInt32](unsafeUninitializedCapacity: width * height) { pixels, count in
            for y in 0..<height {
                memcpy(pixels.baseAddress! + y * width, base + y * stride, width * 4)
            }
            count = pixels.count
        }
        let sharedBits = pixels.reduce(UInt32.max, &)
        guard sharedBits & 0xff000000 == 0xff000000 else { throw EncodingError.nonOpaque }
        return pixels
    }

    private static func prepare(_ batch: [[UInt32]], previous: [UInt32]?, width: Int, height: Int) throws -> [Packet] {
        let results = Mutex([Result<Packet, Error>?](repeating: nil, count: batch.count))
        DispatchQueue.concurrentPerform(iterations: batch.count) { offset in
            let prior = offset == 0 ? previous : batch[offset - 1]
            let result = Result { try packet(batch[offset], previous: prior, width: width, height: height) }
            results.withLock { $0[offset] = result }
        }
        return try results.withLock { try $0.map { try $0!.get() } }
    }

    private static func packet(_ current: [UInt32], previous: [UInt32]?, width: Int, height: Int) throws -> Packet {
        try current.withUnsafeBufferPointer { current in
            try previous?.withUnsafeBufferPointer { previous in
                try packet(current.baseAddress!, previous: previous.baseAddress!, width: width, height: height)
            } ?? packet(current.baseAddress!, previous: nil, width: width, height: height)
        }
    }

    private static func packet(_ current: UnsafePointer<UInt32>, previous: UnsafePointer<UInt32>?,
                               width: Int, height: Int) throws -> Packet {
        var region = Region(x: 0, y: 0, width: width, height: height)
        if let previous {
            guard let changed = changedRegion(current, previous: previous, width: width, height: height) else {
                return Packet(region: Region(x: 0, y: 0, width: 1, height: 1),
                              compressed: try deflate(Data(repeating: 0, count: 5), level: compressionLevel))
            }
            region = changed
        }
        let scanlines = filteredRows(current, previous: previous, width: width, region: region)
        return Packet(region: region, compressed: try deflate(scanlines, level: compressionLevel))
    }

    private static func changedRegion(_ current: UnsafePointer<UInt32>, previous: UnsafePointer<UInt32>,
                                      width: Int, height: Int) -> Region? {
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            let row = current + y * width, prior = previous + y * width
            guard memcmp(row, prior, width * 4) != 0 else { continue }
            top = min(top, y)
            bottom = y
            for x in 0..<left where row[x] != prior[x] {
                left = x
                break
            }
            for x in stride(from: width - 1, to: right, by: -1) where row[x] != prior[x] {
                right = x
                break
            }
        }
        guard right >= 0 else { return nil }
        return Region(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    private static func filteredRows(_ current: UnsafePointer<UInt32>, previous: UnsafePointer<UInt32>?,
                                     width: Int, region: Region) -> Data {
        let rowBytes = region.width * 4
        var result = Data(count: region.height * (rowBytes + 1))
        let workspace = UnsafeMutablePointer<UInt32>.allocate(capacity: (region.width + 1) * 2)
        workspace.initialize(repeating: 0, count: (region.width + 1) * 2)
        defer { workspace.deallocate() }
        var row = workspace + 1, above = workspace + region.width + 2
        let candidates = UnsafeMutablePointer<UInt8>.allocate(capacity: rowBytes * 5)
        defer { candidates.deallocate() }
        result.withUnsafeMutableBytes { bytes in
            let output = bytes.bindMemory(to: UInt8.self).baseAddress!
            for y in 0..<region.height {
                let offset = (region.y + y) * width + region.x
                let pixels = current + offset
                let before = previous.map { $0 + offset }
                for x in 0..<region.width {
                    let pixel = pixels[x]
                    row[x] = before?[x] == pixel ? 0 : (pixel & 0xff00ff00)
                        | (pixel & 0xff) << 16 | (pixel >> 16 & 0xff)
                }
                let scanline = output + y * (rowBytes + 1)
                (row - 1).withMemoryRebound(to: UInt8.self, capacity: rowBytes + 4) { row in
                    (above - 1).withMemoryRebound(to: UInt8.self, capacity: rowBytes + 4) { prior in
                        let filter = filterRow(row + 4, above: prior + 4, count: rowBytes, candidates: candidates)
                        scanline[0] = UInt8(filter)
                        memcpy(scanline + 1, candidates + filter * rowBytes, rowBytes)
                    }
                }
                swap(&row, &above)
            }
        }
        return result
    }

    private static func filterRow(_ row: UnsafePointer<UInt8>, above: UnsafePointer<UInt8>, count: Int,
                                  candidates: UnsafeMutablePointer<UInt8>) -> Int {
        var noneScore = 0, subScore = 0, upScore = 0, averageScore = 0, paethScore = 0
        for i in 0..<count {
            let value = row[i], upper = above[i], left = row[i - 4]
            let upperLeft = above[i - 4]
            let none = value
            let sub = value &- left
            let up = value &- upper
            let average = value &- UInt8((UInt16(left) + UInt16(upper)) / 2)
            let paeth = value &- paethPredictor(left: left, above: upper, upperLeft: upperLeft)
            candidates[i] = none
            candidates[count + i] = sub
            candidates[2 * count + i] = up
            candidates[3 * count + i] = average
            candidates[4 * count + i] = paeth
            noneScore += residualScore(none)
            subScore += residualScore(sub)
            upScore += residualScore(up)
            averageScore += residualScore(average)
            paethScore += residualScore(paeth)
        }
        let scores = [noneScore, subScore, upScore, averageScore, paethScore]
        return scores.indices.min(by: { scores[$0] < scores[$1] })!
    }

    private static func residualScore(_ residual: UInt8) -> Int {
        abs(Int(Int8(bitPattern: residual)))
    }

    private static func paethPredictor(left: UInt8, above: UInt8, upperLeft: UInt8) -> UInt8 {
        let leftDistance = Int(above) - Int(upperLeft)
        let aboveDistance = Int(left) - Int(upperLeft)
        let upperLeftDistance = abs(leftDistance + aboveDistance)
        if abs(leftDistance) <= min(abs(aboveDistance), upperLeftDistance) { return left }
        return abs(aboveDistance) <= upperLeftDistance ? above : upperLeft
    }

    private static func deflate(_ input: Data, level: Int32) throws -> Data {
        var size = compressBound(uLong(input.count))
        var output = Data(count: Int(size))
        let status = output.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                compress2(destination.bindMemory(to: UInt8.self).baseAddress, &size,
                          source.bindMemory(to: UInt8.self).baseAddress, uLong(source.count), level)
            }
        }
        guard status == Z_OK else { throw EncodingError.compression }
        output.count = Int(size)
        return output
    }

    private static func writeHeader(to file: FileHandle, width: Int, height: Int, frameCount: Int,
                                    colorSpace: CGColorSpace?) throws {
        try file.write(contentsOf: Data([137, 80, 78, 71, 13, 10, 26, 10]))
        var header = Data()
        appendBigEndian(UInt32(width), to: &header)
        appendBigEndian(UInt32(height), to: &header)
        header.append(contentsOf: [8, 6, 0, 0, 0])
        try writeChunk("IHDR", header, to: file)
        if let profile = colorSpace?.copyICCData() {
            let prefix = Data("ICC Profile\0\0".utf8)
            try writeChunk("iCCP", deflate(profile as Data, level: compressionLevel), prefix: prefix, to: file)
        } else {
            try writeChunk("sRGB", Data([0]), to: file)
        }
        var animation = Data()
        appendBigEndian(UInt32(frameCount), to: &animation)
        appendBigEndian(UInt32(0), to: &animation)
        try writeChunk("acTL", animation, to: file)
    }

    private static func appendBigEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    private static func writeChunk(_ type: String, _ data: Data = Data(), prefix: Data = Data(),
                                   to file: FileHandle) throws {
        var header = Data()
        appendBigEndian(UInt32(prefix.count + data.count), to: &header)
        header.append(contentsOf: type.utf8)
        header.append(prefix)
        var checksum = header.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress! + 4, uInt($0.count - 4)) }
        if !data.isEmpty {
            checksum = data.withUnsafeBytes { crc32(checksum, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count)) }
        }
        var trailer = Data()
        appendBigEndian(UInt32(checksum), to: &trailer)
        try file.write(contentsOf: header)
        if !data.isEmpty { try file.write(contentsOf: data) }
        try file.write(contentsOf: trailer)
    }
}

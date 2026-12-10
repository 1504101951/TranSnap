import CoreVideo
import Foundation
import Synchronization

enum GIFEncoder {
    static func encode(width: Int, height: Int, frameCount: Int, delay: (Int) -> Int, destination: URL,
                       progress: (Double) -> Void, frames: @escaping ((Int, CVPixelBuffer) throws -> Void) throws -> Void) throws {
        guard (1...65535).contains(width), (1...65535).contains(height), frameCount > 0 else {
            throw GIFExporter.ExportError(message: "GIF尺寸或帧数无效。")
        }
        func scan(_ visit: (Int, CVPixelBuffer) throws -> Void) throws {
            var count = 0
            try frames { index, frame in
                try Task.checkCancellation()
                guard index == count, index < frameCount else {
                    throw GIFExporter.ExportError(message: "GIF输入帧序号无效。")
                }
                try visit(index, frame)
                count += 1
            }
            guard count == frameCount else { throw GIFExporter.ExportError(message: "GIF输入帧数不足。") }
            try Task.checkCancellation()
        }

        func withFrameBytes<T>(_ frame: CVPixelBuffer, _ read: (UnsafeRawPointer, Int) -> T) throws -> T {
            guard CVPixelBufferGetWidth(frame) == width, CVPixelBufferGetHeight(frame) == height,
                  CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else {
                throw GIFExporter.ExportError(message: "GIF无法读取指定尺寸的BGRA帧。")
            }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(frame) else {
                throw GIFExporter.ExportError(message: "GIF输入帧没有像素数据。")
            }
            return read(UnsafeRawPointer(base), CVPixelBufferGetBytesPerRow(frame))
        }

        var histogram = [ColorSum](repeating: ColorSum(), count: 32768)
        progress(0)
        try scan { index, frame in
            try withFrameBytes(frame) { base, bytesPerRow in
                for y in stride(from: (index / 4 % 4) % height, to: height, by: 4) {
                    let row = base + y * bytesPerRow
                    for x in stride(from: (index % 4) % width, to: width, by: 4) {
                        let pixel = row.loadUnaligned(fromByteOffset: x * 4, as: UInt32.self)
                        histogram[colorBin(pixel)].add(pixel)
                    }
                }
            }
            progress(0.5 * Double(index + 1) / Double(frameCount))
        }
        let colors = palette(histogram)
        let lookup = colorLookup(histogram, colors: colors)
        try Task.checkCancellation()
        try Data().write(to: destination, options: .withoutOverwriting)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: destination) } }
        let file = try FileHandle(forWritingTo: destination)
        try file.write(contentsOf: header(width: width, height: height, colors: colors))
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        var batch = [[UInt32]]()
        var previous: [UInt8]?
        try scan { index, frame in
            let copied = try withFrameBytes(frame) { base, bytesPerRow in
                [UInt32](unsafeUninitializedCapacity: width * height) { pixels, count in
                    for y in 0..<height {
                        memcpy(pixels.baseAddress! + y * width, base + y * bytesPerRow, width * 4)
                    }
                    count = pixels.count
                }
            }
            batch.append(copied)
            let capacity = previous == nil ? cores : max(1, cores - 1)
            guard batch.count == capacity || index + 1 == frameCount else { return }
            let first = index + 1 - batch.count
            let indexed = parallelMap(batch) { _, pixels in pixels.map { lookup[colorBin($0)] } }
            batch.removeAll(keepingCapacity: true)
            try Task.checkCancellation()
            let prior = previous
            let delays = (first...index).map(delay)
            let packets = parallelMap(indexed) { offset, current in
                packet(current, previous: offset == 0 ? prior : indexed[offset - 1], width: width,
                       height: height, delay: delays[offset])
            }
            previous = indexed.last
            for (offset, packet) in packets.enumerated() {
                try Task.checkCancellation()
                try file.write(contentsOf: packet)
                progress(0.5 + 0.5 * Double(first + offset + 1) / Double(frameCount))
            }
        }
        try file.write(contentsOf: [0x3b])
        try file.close()
        try Task.checkCancellation()
        completed = true
    }

    private static func parallelMap<Input: Sendable, Output: Sendable>(
        _ input: [Input], transform: @Sendable (Int, Input) -> Output
    ) -> [Output] {
        let results = Mutex([Output?](repeating: nil, count: input.count))
        DispatchQueue.concurrentPerform(iterations: input.count) { index in
            let result = transform(index, input[index])
            results.withLock { $0[index] = result }
        }
        return results.withLock { $0.map { $0! } }
    }

    private struct ColorSum {
        var count = 0.0
        var red = 0.0
        var green = 0.0
        var blue = 0.0

        mutating func add(_ pixel: UInt32) {
            count += 1
            red += Double(pixel >> 16 & 255)
            green += Double(pixel >> 8 & 255)
            blue += Double(pixel & 255)
        }

        static func + (lhs: Self, rhs: Self) -> Self {
            Self(count: lhs.count + rhs.count, red: lhs.red + rhs.red, green: lhs.green + rhs.green, blue: lhs.blue + rhs.blue)
        }

        static func - (lhs: Self, rhs: Self) -> Self {
            Self(count: lhs.count - rhs.count, red: lhs.red - rhs.red, green: lhs.green - rhs.green, blue: lhs.blue - rhs.blue)
        }

        var score: Double { (red * red + green * green + blue * blue) / count }

        var mean: UInt32 {
            UInt32((red / count).rounded()) << 16 | UInt32((green / count).rounded()) << 8 | UInt32((blue / count).rounded())
        }
    }

    private static func colorBin(_ pixel: UInt32) -> Int {
        Int((pixel >> 9) & 0x7c00 | (pixel >> 6) & 0x03e0 | (pixel >> 3) & 31)
    }

    private static func palette(_ histogram: [ColorSum]) -> [UInt32] {
        struct Box {
            let bins: [Int]
            let color: UInt32
            var gain = 0.0
            var axis = 0
            var cut = 0
        }

        func box(_ bins: [Int]) -> Box {
            let total = bins.reduce(ColorSum()) { $0 + histogram[$1] }
            var best = Box(bins: bins, color: total.mean)
            guard bins.count > 1 else { return best }
            for axis in [10, 5, 0] {
                var planes = [ColorSum](repeating: ColorSum(), count: 32)
                for bin in bins {
                    let plane = bin >> axis & 31
                    planes[plane] = planes[plane] + histogram[bin]
                }
                var left = ColorSum()
                for cut in 0..<31 {
                    left = left + planes[cut]
                    let right = total - left
                    guard left.count > 0, right.count > 0 else { continue }
                    let gain = left.score + right.score - total.score
                    if gain > best.gain {
                        best.gain = gain
                        best.axis = axis
                        best.cut = cut
                    }
                }
            }
            return best
        }

        var boxes = [box(histogram.indices.filter { histogram[$0].count > 0 })]
        while boxes.count < 255, let index = boxes.indices.max(by: { boxes[$0].gain < boxes[$1].gain }) {
            let split = boxes[index]
            guard split.gain > 0 else { break }
            boxes[index] = box(split.bins.filter { ($0 >> split.axis & 31) <= split.cut })
            boxes.append(box(split.bins.filter { ($0 >> split.axis & 31) > split.cut }))
        }
        return boxes.map(\.color)
    }

    private static func colorLookup(_ histogram: [ColorSum], colors: [UInt32]) -> [UInt8] {
        histogram.indices.map { bin in
            let centerRed = UInt32((bin >> 10) * 8 + 4)
            let centerGreen = UInt32((bin >> 5 & 31) * 8 + 4)
            let center = centerRed << 16 | centerGreen << 8 | UInt32((bin & 31) * 8 + 4)
            let sample = histogram[bin].count == 0 ? center : histogram[bin].mean
            let red = Int(sample >> 16), green = Int(sample >> 8 & 255), blue = Int(sample & 255)
            var nearest = 0, shortest = Int.max
            for (index, color) in colors.enumerated() {
                let dr = Int(color >> 16) - red, dg = Int(color >> 8 & 255) - green, db = Int(color & 255) - blue
                let distance = dr * dr + dg * dg + db * db
                if distance < shortest {
                    nearest = index
                    shortest = distance
                }
            }
            return UInt8(nearest)
        }
    }

    private static func appendWord(_ value: Int, to data: inout Data) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(value >> 8))
    }

    private static func header(width: Int, height: Int, colors: [UInt32]) -> Data {
        var data = Data("GIF89a".utf8)
        appendWord(width, to: &data)
        appendWord(height, to: &data)
        data.append(contentsOf: [0xf7, 0, 0])
        for index in 0..<256 {
            let color = index < colors.count ? colors[index] : 0
            data.append(contentsOf: [UInt8(color >> 16), UInt8(truncatingIfNeeded: color >> 8), UInt8(truncatingIfNeeded: color)])
        }
        data.append(contentsOf: [0x21, 0xff, 11])
        data.append(contentsOf: "NETSCAPE2.0".utf8)
        data.append(contentsOf: [3, 1, 0, 0, 0])
        return data
    }

    private static func packet(_ current: [UInt8], previous: [UInt8]?, width: Int, height: Int, delay: Int) -> Data {
        var left = 0, top = 0, regionWidth = width, regionHeight = height
        var pixels = current
        if let previous {
            left = width
            top = height
            var right = -1, bottom = -1
            for y in 0..<height {
                let row = y * width
                for x in 0..<width where current[row + x] != previous[row + x] {
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = y
                }
            }
            if right < 0 {
                left = 0
                top = 0
                regionWidth = 1
                regionHeight = 1
                pixels = [255]
            } else {
                regionWidth = right - left + 1
                regionHeight = bottom - top + 1
                pixels = [UInt8](unsafeUninitializedCapacity: regionWidth * regionHeight) { region, count in
                    for y in 0..<regionHeight {
                        let row = (top + y) * width + left
                        for x in 0..<regionWidth {
                            region[y * regionWidth + x] = current[row + x] == previous[row + x] ? 255 : current[row + x]
                        }
                    }
                    count = region.count
                }
            }
        }
        var data = Data([0x21, 0xf9, 4, previous == nil ? 4 : 5])
        appendWord(delay, to: &data)
        data.append(contentsOf: [255, 0, 0x2c])
        for value in [left, top, regionWidth, regionHeight] { appendWord(value, to: &data) }
        data.append(contentsOf: [0, 8])
        let codes = lzw(pixels)
        for start in stride(from: 0, to: codes.count, by: 255) {
            let end = min(start + 255, codes.count)
            data.append(UInt8(end - start))
            data.append(contentsOf: codes[start..<end])
        }
        data.append(0)
        return data
    }

    private static func lzw(_ pixels: [UInt8]) -> [UInt8] {
        var bytes = [UInt8]()
        var bits = 0, pending = 0, width = 9, nextCode = 258
        func emit(_ code: Int) {
            bits |= code << pending
            pending += width
            while pending >= 8 {
                bytes.append(UInt8(truncatingIfNeeded: bits))
                bits >>= 8
                pending -= 8
            }
        }

        var table = [Int](repeating: -1, count: 8192)
        var prefix = Int(pixels[0]), length = 1
        let maxPhraseLength = 1000 * 9 / 8
        emit(256)
        for pixel in pixels.dropFirst() {
            let key = prefix << 8 | Int(pixel)
            var slot = ((key &* 2654435761) >> 19) & 8191
            while table[slot] >= 0 && table[slot] >> 12 != key { slot = (slot + 1) & 8191 }
            if table[slot] >= 0 {
                prefix = table[slot] & 4095
                length += 1
                continue
            }
            emit(prefix)
            if nextCode == 1 << width && width < 12 { width += 1 }
            if nextCode < 4096 {
                if length < maxPhraseLength { table[slot] = key << 12 | nextCode }
                nextCode += 1
            } else {
                emit(256)
                table.withUnsafeMutableBytes { _ = memset($0.baseAddress!, 0xff, $0.count) }
                width = 9
                nextCode = 258
            }
            prefix = Int(pixel)
            length = 1
        }
        emit(prefix)
        if nextCode == 1 << width && width < 12 { width += 1 }
        emit(257)
        if pending > 0 { bytes.append(UInt8(truncatingIfNeeded: bits)) }
        return bytes
    }
}

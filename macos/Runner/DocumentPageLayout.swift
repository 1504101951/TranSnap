import AppKit
import CoreText
import PDFKit

struct DocumentColor: Equatable, Hashable, Sendable {
    var red: UInt8 = 0
    var green: UInt8 = 0
    var blue: UInt8 = 0

    init(red: UInt8 = 0, green: UInt8 = 0, blue: UInt8 = 0) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ color: NSColor) {
        guard let color = color.usingColorSpace(.sRGB) else {
            self.init()
            return
        }
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        self.init(red: byte(color.redComponent), green: byte(color.greenComponent), blue: byte(color.blueComponent))
    }

    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    func distance(to other: DocumentColor) -> Int {
        max(abs(Int(red) - Int(other.red)), abs(Int(green) - Int(other.green)), abs(Int(blue) - Int(other.blue)))
    }
}

struct DocumentGlyph {
    var text: String
    var rect: CGRect
    var size: CGFloat
    var bold = false
    var color = DocumentColor()
    var index: Int
    var spaced = false
}

struct DocumentSegment: Sendable {
    var start: Int
    var end: Int
    var rect: CGRect

    func shifted(by offset: Int) -> DocumentSegment {
        DocumentSegment(start: start + offset, end: end + offset, rect: rect)
    }
}

struct DocumentTerm: Sendable {
    let source: Range<Int>
    let target: Range<Int>

    init?(_ values: [Int]) {
        guard values.count == 4, values[0] < values[1], values[2] < values[3] else { return nil }
        source = values[0]..<values[1]
        target = values[2]..<values[3]
    }
}

struct DocumentTranslation: Sendable {
    let text: String
    var terms: [DocumentTerm] = []

    static func values(_ data: [String: Any]) -> [Int: DocumentTranslation] {
        let terms = data["terms"] as? [Int: [[Int]]] ?? [:]
        return (data["texts"] as? [Int: String] ?? [:]).reduce(into: [:]) { result, item in
            result[item.key] = DocumentTranslation(
                text: item.value, terms: (terms[item.key] ?? []).compactMap(DocumentTerm.init)
            )
        }
    }
}

struct DocumentRow: Sendable {
    static let glyphCenter: CGFloat = 0.36

    let rect: CGRect
    let baseline: CGFloat
    let segments: Range<Int>
}

struct DocumentRegion: Sendable {
    var bounds: CGRect
    var source: [CGRect]
    var target: [CGRect]

    var channelValue: [String: Any] {
        func values(_ rect: CGRect) -> [Double] { [rect.minX, rect.minY, rect.width, rect.height] }
        return ["bounds": values(bounds), "source": source.map(values), "target": target.map(values)]
    }
}

struct DocumentParagraph: Sendable {
    var text: String
    var lines: [CGRect]
    var segments: [DocumentSegment] = []
    var size: CGFloat
    var bold = false
    var color: DocumentColor?
    var firstWord: CGFloat = 0

    var rect: CGRect { lines.dropFirst().reduce(lines[0]) { $0.union($1) } }

    static func join(_ first: String, _ second: String) -> String {
        guard let last = first.unicodeScalars.last, let next = second.unicodeScalars.first else { return first + second }
        let compact = isWide(last) && isWide(next)
            || first.range(of: #"\p{L}-$"#, options: .regularExpression) != nil
        return first + (compact ? "" : " ") + second
    }

    static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        ScreenCaptureService.isCJK(scalar.value) || (0x3000...0x303F).contains(scalar.value)
            || (0xFF00...0xFFEF).contains(scalar.value)
    }

    static func fontSize(_ text: String, lines: [CGRect]) -> CGFloat {
        let units = text.unicodeScalars.reduce(CGFloat(0)) { total, scalar in
            if isWide(scalar) { return total + 1 }
            if scalar.properties.isUppercase { return total + 0.67 }
            if scalar.properties.isAlphabetic { return total + 0.52 }
            return total + (scalar.properties.numericType == nil ? 0.3 : 0.6)
        }
        let heights = lines.map(\.height).sorted()
        let height = heights[heights.count / 2]
        return min(max(lines.reduce(0) { $0 + $1.width } / units, height * 0.6), height * 0.9)
    }

    static func hasMarker(_ text: String) -> Bool {
        text.range(of: #"^(?:[•·●○■□▪◦*]|-(?![0-9])|[0-9]+(?:\)|）|、|\.(?![0-9]))|[(（][0-9一二三四五六七八九十]+[)）]|[一二三四五六七八九十]+、)"#,
                   options: .regularExpression) != nil
    }

    static func lines(_ glyphs: [DocumentGlyph], split: (CGRect, CGRect) -> Bool) -> [DocumentParagraph] {
        var rows: [[DocumentGlyph]] = []
        for glyph in glyphs.sorted(by: { $0.rect.midY < $1.rect.midY }) {
            guard let anchor = rows.last?.first?.rect else {
                rows.append([glyph])
                continue
            }
            let small = min(anchor.height, glyph.rect.height)
            let large = max(anchor.height, glyph.rect.height)
            if abs(anchor.midY - glyph.rect.midY) < (small > large / 2 ? large : small) / 2 {
                rows[rows.count - 1].append(glyph)
            } else {
                rows.append([glyph])
            }
        }
        return rows.flatMap { row in
            var runs: [[DocumentGlyph]] = []
            for glyph in row.sorted(by: { ($0.rect.minX, $0.index) < ($1.rect.minX, $1.index) }) {
                guard let last = runs.last?.last?.rect else {
                    runs.append([glyph])
                    continue
                }
                let gap = glyph.rect.minX - last.maxX
                if gap > max(last.height, glyph.rect.height) * 1.5 || split(last, glyph.rect) {
                    runs.append([glyph])
                } else {
                    runs[runs.count - 1].append(glyph)
                }
            }
            return runs.map(line)
        }
    }

    private static func line(_ glyphs: [DocumentGlyph]) -> DocumentParagraph {
        let rightToLeft = glyphs.contains {
            $0.text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) }
        }
        let ordered = rightToLeft ? glyphs.sorted { $0.index < $1.index } : glyphs
        var text = ""
        var count = 0
        var segments: [DocumentSegment] = []
        var word: CGFloat?
        for (index, glyph) in ordered.enumerated() {
            if index > 0 {
                let previous = ordered[index - 1]
                let wide = isWide(previous.text.unicodeScalars.last!) && isWide(glyph.text.unicodeScalars.first!)
                let gap = glyph.rect.minX - previous.rect.maxX
                let space = rightToLeft ? glyph.spaced
                    : gap > glyph.rect.height * 0.3 && !wide || glyph.spaced && gap > glyph.rect.height * 0.12
                if word == nil, space || isWide(glyph.text.unicodeScalars.first!) {
                    word = previous.rect.maxX - ordered[0].rect.minX
                }
                if space {
                    text += " "
                    count += 1
                }
            }
            text += glyph.text
            let end = count + glyph.text.utf16.count
            segments.append(DocumentSegment(start: count, end: end, rect: glyph.rect))
            count = end
        }
        let sizes = glyphs.map(\.size).sorted()
        let colors = Dictionary(grouping: glyphs, by: \.color)
        let rect = glyphs.dropFirst().reduce(glyphs[0].rect) { $0.union($1.rect) }
        return DocumentParagraph(
            text: text, lines: [rect], segments: segments, size: sizes[sizes.count / 2],
            bold: glyphs.count { $0.bold } * 2 > glyphs.count,
            color: colors.max { $0.value.count < $1.value.count }?.key,
            firstWord: abs(word ?? rect.width)
        )
    }

    static func group(_ lines: [DocumentParagraph], split: (CGRect, CGRect) -> Bool) -> [DocumentParagraph] {
        lines.reduce(into: []) { result, line in
            guard let index = result.lastIndex(where: { $0.continues(with: line, split: split) }) else {
                result.append(line)
                return
            }
            result[index].text = join(result[index].text, line.text)
            let offset = result[index].text.utf16.count - line.text.utf16.count
            result[index].segments += line.segments.map { $0.shifted(by: offset) }
            result[index].lines += line.lines
        }
    }

    private func continues(with line: DocumentParagraph, split: (CGRect, CGRect) -> Bool) -> Bool {
        let next = line.lines[0]
        let last = lines[lines.count - 1]
        let gap = next.minY - last.maxY
        guard abs(size - line.size) <= max(size, line.size) * 0.2,
              gap >= -next.height * 0.3, gap <= next.height * 1.4,
              lines.count > 1 || bold == line.bold,
              !Self.hasMarker(line.text) else { return false }
        if lines.count > 1, gap > last.minY - lines[lines.count - 2].maxY + next.height * 0.5 { return false }
        let right = max(rect.maxX, next.maxX)
        guard right - last.maxX <= line.firstWord + size * 1.5 else { return false }
        let offset = next.minX - lines[min(1, lines.count - 1)].minX
        let indented = lines.count == 1 && offset < 0 && offset >= -size * 2.5
        let hanging = lines.count == 1 && offset > 0 && offset <= size * 3 && Self.hasMarker(text)
        return (abs(offset) < size || indented || hanging) && !split(last, next)
    }
}

struct DocumentRaster: Sendable {
    let width: Int
    let height: Int
    let scale: CGFloat
    private let pixels: [UInt8]

    init(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) throws {
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        let row = width * 4
        var data = [UInt8](repeating: 255, count: row * height)
        let drawn = data.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.scaleBy(x: scale, y: scale)
            draw(context)
            return true
        }
        guard drawn else { throw CocoaError(.fileReadCorruptFile) }
        self.width = width
        self.height = height
        self.scale = scale
        pixels = data
    }

    func color(_ x: Int, _ y: Int) -> DocumentColor {
        let index = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return DocumentColor(red: pixels[index], green: pixels[index + 1], blue: pixels[index + 2])
    }

    func pixel(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    }

    func ink(row y: Int, _ columns: ClosedRange<Int>, on background: DocumentColor) -> Double {
        fraction(columns.count, columns.lazy.map { color($0, y) }, background)
    }

    func ink(column x: Int, _ rows: ClosedRange<Int>, on background: DocumentColor) -> Double {
        fraction(rows.count, rows.lazy.map { color(x, $0) }, background)
    }

    private func fraction(_ count: Int, _ colors: some Sequence<DocumentColor>, _ background: DocumentColor) -> Double {
        Double(colors.count { $0.distance(to: background) > Self.tolerance }) / Double(count)
    }

    func background(around rect: CGRect) -> DocumentColor {
        let box = pixel(rect).insetBy(dx: -2, dy: -2)
        var counts: [DocumentColor: Int] = [:]
        for x in Int(box.minX)...Int(box.maxX) {
            counts[color(x, Int(box.minY)), default: 0] += 1
            counts[color(x, Int(box.maxY)), default: 0] += 1
        }
        for y in Int(box.minY)...Int(box.maxY) {
            counts[color(Int(box.minX), y), default: 0] += 1
            counts[color(Int(box.maxX), y), default: 0] += 1
        }
        return counts.max { $0.value < $1.value }!.key
    }

    func foreground(in rect: CGRect, on background: DocumentColor) -> DocumentColor {
        let box = pixel(rect)
        var best = background
        for y in Int(box.minY)...Int(box.maxY) {
            for x in Int(box.minX)...Int(box.maxX) where color(x, y).distance(to: background) > best.distance(to: background) {
                best = color(x, y)
            }
        }
        return best
    }

    func extent(_ rect: CGRect, on background: DocumentColor) -> ClosedRange<CGFloat>? {
        let box = pixel(rect)
        let columns = Int(box.minX) - 1...Int(box.maxX) + 1
        let rows = (Int(box.minY)...Int(box.maxY)).filter {
            let ink = ink(row: $0, columns, on: background)
            return ink > 0 && ink < Self.solid
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        return CGFloat(first) / scale...CGFloat(last + 1) / scale
    }

    func strokes(across rect: CGRect, baseline: CGFloat, size: CGFloat, on background: DocumentColor) -> [ClosedRange<CGFloat>] {
        let box = pixel(rect)
        let columns = Int(box.minX) - 1...Int(box.maxX) + 1
        return (Int((baseline - size * 0.7) * scale)...Int((baseline + size * 0.35) * scale))
            .filter { ink(row: $0, columns, on: background) >= Self.solid }
            .reduce(into: [ClosedRange<Int>]()) { result, y in
                if let last = result.last, last.upperBound == y - 1 {
                    result[result.count - 1] = last.lowerBound...y
                } else {
                    result.append(y...y)
                }
            }
            .filter { CGFloat($0.count) <= max(2, size * scale * 0.2) }
            .map { CGFloat($0.lowerBound) / scale - baseline...CGFloat($0.upperBound + 1) / scale - baseline }
    }

    func ruled(between first: CGRect, and second: CGRect) -> Bool {
        let beside = second.minX >= first.maxX
        let area = beside
            ? CGRect(x: first.maxX, y: second.minY, width: second.minX - first.maxX, height: second.height)
            : CGRect(x: second.minX, y: first.maxY, width: min(second.width, 40), height: max(0, second.minY - first.maxY))
        let box = pixel(area)
        let columns = Int(box.minX)...Int(box.maxX)
        let rows = Int(box.minY)...Int(box.maxY)
        let background = background(around: second)
        return beside
            ? columns.contains { ink(column: $0, rows, on: background) >= Self.solid }
            : rows.contains { ink(row: $0, columns, on: background) >= Self.solid }
    }

    func refined(_ glyphs: [DocumentGlyph]) -> [DocumentGlyph] {
        let ratios = glyphs.filter { $0.size > 0 }.map { $0.rect.height / $0.size }.sorted()
        let ratio = ratios.isEmpty ? 0 : ratios[ratios.count / 2]
        var result = glyphs
        var occupied: [CGRect] = []
        var stretched: [(index: Int, height: CGFloat)] = []
        for index in result.indices {
            let glyph = result[index]
            let tall = glyph.size > 0 && glyph.rect.height > glyph.size * ratio * 1.5
            let height = tall ? glyph.size * ratio : glyph.rect.height
            if !(height * 0.4...height * 1.3).contains(glyph.size) { result[index].size = height * 0.75 }
            if tall || glyph.rect.width > result[index].size * 1.25 {
                stretched.append((index, height))
            } else {
                occupied.append(glyph.rect)
            }
        }
        let order = result.indices.sorted { result[$0].index < result[$1].index }
        var pending = Dictionary(uniqueKeysWithValues: stretched.map { ($0.index, $0.height) })
        for (position, index) in order.enumerated() {
            guard let height = pending.removeValue(forKey: index) else { continue }
            let glyph = result[index]
            let parts = parts(of: glyph.rect, size: glyph.size, height: height, avoiding: occupied)
            let previous = position > 0 ? result[order[position - 1]].rect : nil
            let next = position + 1 < order.count && pending[order[position + 1]] == nil
                ? result[order[position + 1]].rect : nil
            func adjoins(_ first: CGRect, _ second: CGRect) -> Bool {
                abs(second.minX - first.maxX) < glyph.size && first.minY < second.midY && second.midY < first.maxY
            }
            guard let rect = parts.first(where: { part in previous.map { adjoins($0, part) } ?? false })
                ?? parts.first(where: { part in next.map { adjoins(part, $0) } ?? false }) ?? parts.first else { continue }
            result[index].rect = rect
            occupied.append(rect)
        }
        return result
    }

    private func parts(of rect: CGRect, size: CGFloat, height: CGFloat, avoiding occupied: [CGRect]) -> [CGRect] {
        let box = pixel(rect)
        let columns = max(0, Int(box.minX))...min(width - 1, max(Int(box.minX), Int(box.maxX)))
        let rows = max(0, Int(box.minY))...min(self.height - 1, max(Int(box.minY), Int(box.maxY)))
        let background = background(around: rect)
        let taken = occupied.filter { $0.intersects(rect) }
        let masks = taken.map { pixel($0.insetBy(dx: -size * 0.06, dy: -size * 0.15)) }
        let openColumns = columns.filter { ink(column: $0, rows, on: background) < Self.solid }
        let openRows = rows.filter { ink(row: $0, columns, on: background) < Self.solid }
        func inked(_ x: Int, _ y: Int) -> Bool {
            let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
            return color(x, y).distance(to: background) > Self.tolerance && !masks.contains { $0.contains(point) }
        }
        func runs(_ values: [Int]) -> [ClosedRange<Int>] {
            values.reduce(into: []) { result, value in
                guard let last = result.last, CGFloat(value - last.upperBound) <= size * scale * 0.5 else {
                    result.append(value...value)
                    return
                }
                result[result.count - 1] = last.lowerBound...value
            }
        }
        let found = runs(openRows.filter { row in openColumns.contains { inked($0, row) } }).flatMap { band in
            let lines = openRows.filter(band.contains)
            return runs(openColumns.filter { column in lines.contains { inked(column, $0) } }).flatMap { span in
                let filled = openColumns.filter(span.contains)
                return runs(lines.filter { row in filled.contains { inked($0, row) } }).map { ($0, span) }
            }
        }
        let speck = size * scale * 0.2
        let visible = found.filter { band, span in
            CGFloat(span.count) > speck || CGFloat(band.count) > speck && CGFloat(band.count) < size * scale * 1.5
        }
        return (visible.isEmpty ? found : visible).map { band, span in
            let left = max(rect.minX, CGFloat(span.lowerBound) / scale - size * 0.06)
            let right = min(rect.maxX, CGFloat(span.upperBound + 1) / scale + size * 0.06)
            let middle = CGFloat(band.lowerBound + band.upperBound + 1) / 2 / scale
            let line = taken.filter { $0.minY <= middle && middle <= $0.maxY }
                .min { abs($0.midX - left) < abs($1.midX - left) }
            let top = line?.minY ?? min(max(rect.minY, middle - height / 2), rect.maxY - height)
            return CGRect(x: left, y: top, width: right - left, height: line?.height ?? height)
        }
    }

    static let tolerance = 24
    static let solid = 0.98
}

struct DocumentBlock: Sendable {
    let text: String
    let rect: CGRect
    let segments: [DocumentSegment]
    let rows: [DocumentRow]
    let strokes: [[ClosedRange<CGFloat>]]
    let pitch: CGFloat?
    let hanging: CGFloat
    let size: CGFloat
    let bold: Bool
    let color: DocumentColor
    let background: DocumentColor
    let cover: CGRect
    let headroom: CGFloat
    var box: CGRect

    init(_ paragraph: DocumentParagraph, raster: DocumentRaster, page: CGSize, right: CGFloat) {
        let rect = paragraph.rect
        let size = paragraph.size
        let background = raster.background(around: rect)
        let scale = raster.scale
        let bounds = raster.pixel(rect)
        let columns = max(0, Int(bounds.minX))...min(raster.width - 1, max(Int(bounds.minX), Int(bounds.maxX)))
        let step = Int((size * scale / 4).rounded(.up))
        func edge(from start: CGFloat, by direction: Int, reach: Int, ink: (Int) -> Double) -> CGFloat {
            let origin = Int(start)
            for offset in -step...reach {
                let value = ink(origin + offset * direction)
                if value >= DocumentRaster.solid { return CGFloat(origin + offset * direction) }
                if offset >= 0, value == 0 {
                    let next = origin + (offset + 1) * direction
                    return CGFloat(ink(next) == 0 ? next : origin + offset * direction)
                }
            }
            return CGFloat(origin + reach * direction)
        }
        let top = max(0, edge(from: bounds.minY, by: -1, reach: step * 2) { raster.ink(row: $0, columns, on: background) } + 1)
        let bottom = min(CGFloat(raster.height),
                         edge(from: bounds.maxY, by: 1, reach: step * 2) { raster.ink(row: $0, columns, on: background) })
        let band = Int(top)...max(Int(top), Int(bottom) - 1)
        let left = max(0, edge(from: bounds.minX, by: -1, reach: step) { raster.ink(column: $0, band, on: background) } + 1)
        let trailing = min(CGFloat(raster.width),
                           edge(from: bounds.maxX, by: 1, reach: step) { raster.ink(column: $0, band, on: background) })
        let cover = CGRect(x: left / scale, y: top / scale, width: (trailing - left) / scale, height: (bottom - top) / scale)

        let limit = Int(max(right, rect.maxX) * scale)
        let blocked = (Int(trailing)...max(Int(trailing), limit)).first { raster.ink(column: $0, band, on: background) > 0 }
        let boxRight = blocked.map { max(rect.maxX, CGFloat($0) / scale - size * 0.4) } ?? max(right, rect.maxX)
        let span = Int(left)...max(Int(left), min(raster.width - 1, Int(boxRight * scale)))
        let floor = Int(max(page.height * 0.96, cover.maxY) * scale)
        let obstacle = (Int(bottom)...max(Int(bottom), floor)).first { raster.ink(row: $0, span, on: background) > 0 }
        let boxBottom = obstacle.map { max(cover.maxY, CGFloat($0) / scale - size * 0.3) } ?? CGFloat(floor) / scale

        let ceiling = max(0, Int(top) - Int(size * scale * 3))
        let above = (ceiling..<max(ceiling, Int(top) - 1)).last { raster.ink(row: $0, span, on: background) > 0 }
        let ruled = above.map { raster.ink(row: $0, span, on: background) >= DocumentRaster.solid } ?? false

        headroom = ruled ? max(0, cover.minY - CGFloat(above! + 1) / scale - size * 0.3) : 0
        text = paragraph.text
        self.rect = rect
        segments = paragraph.segments
        let rows = Self.rows(paragraph, size: size, raster: raster, on: background)
        self.rows = rows
        strokes = rows.flatMap { row in
            paragraph.segments[row.segments].map { raster.strokes(across: $0.rect, baseline: row.baseline, size: size, on: background) }
        }
        pitch = rows.count > 1 ? (rows[rows.count - 1].baseline - rows[0].baseline) / CGFloat(rows.count - 1) : nil
        hanging = paragraph.lines.count > 1 ? paragraph.lines[1].minX - paragraph.lines[0].minX : 0
        self.size = size
        bold = paragraph.bold
        color = paragraph.color ?? raster.foreground(in: rect, on: background)
        self.background = background
        self.cover = cover
        box = CGRect(x: rect.minX, y: cover.minY, width: boxRight - rect.minX, height: boxBottom - cover.minY)
    }

    private static func rows(_ paragraph: DocumentParagraph, size: CGFloat, raster: DocumentRaster,
                             on background: DocumentColor) -> [DocumentRow] {
        func median(_ values: [CGFloat]) -> CGFloat? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
        let text = paragraph.text as NSString
        var start = 0
        return paragraph.lines.map { line in
            let rest = paragraph.segments[start...]
            let end = rest.firstIndex { !(line.minY...line.maxY).contains($0.rect.midY) } ?? paragraph.segments.count
            defer { start = end }
            var centers: [CGFloat] = []
            var bottoms: [CGFloat] = []
            for segment in paragraph.segments[start..<end] {
                guard let ink = raster.extent(segment.rect, on: background) else { continue }
                let glyph = text.substring(with: NSRange(location: segment.start, length: segment.end - segment.start))
                if glyph.unicodeScalars.contains(where: { ScreenCaptureService.isCJK($0.value) }) {
                    centers.append((ink.lowerBound + ink.upperBound) / 2)
                } else {
                    bottoms.append(ink.upperBound)
                }
            }
            let baseline = median(centers).map { $0 + size * DocumentRow.glyphCenter }
                ?? median(bottoms) ?? line.midY + size * DocumentRow.glyphCenter
            return DocumentRow(rect: line, baseline: baseline, segments: start..<end)
        }
    }

    var reflows: Bool {
        rows.last?.segments.upperBound == segments.count && !segments.isEmpty && !text.unicodeScalars.contains {
            (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value)
        }
    }

    func source(_ range: Range<Int>) -> [CGRect] {
        segments.filter { $0.start < range.upperBound && $0.end > range.lowerBound }.reduce(into: []) { result, segment in
            guard let last = result.last, last.minY < segment.rect.midY, segment.rect.midY < last.maxY else {
                result.append(segment.rect)
                return
            }
            result[result.count - 1] = last.union(segment.rect)
        }
    }

    static func separated(_ blocks: [DocumentBlock]) -> [DocumentBlock] {
        var result = blocks
        for index in result.indices {
            let block = result[index]
            let next = result.indices.filter { other in
                other != index && result[other].box.minX < block.box.maxX && result[other].box.maxX > block.box.minX
                    && result[other].cover.minY >= block.cover.maxY
            }.map { result[$0].cover.minY - block.size * 0.3 }.min()
            guard let next else { continue }
            result[index].box.size.height = max(block.cover.height, min(block.box.height, next - block.box.minY))
        }
        return result
    }
}

struct DocumentText {
    struct Line {
        let line: CTLine
        let origin: CGPoint
        let width: CGFloat
    }

    struct Run {
        let start: Int
        let text: CTLine
        let origin: CGPoint
        var copied: (source: CGRect, top: CGFloat)?
        var strokes: [CGRect] = []
    }

    let size: CGFloat
    let scale: CGFloat
    let lines: [Line]
    let ascent: CGFloat
    let descent: CGFloat
    var runs: [Run] = []

    var bounds: CGRect {
        lines.reduce(CGRect.null) { $0.union(rect($1, from: 0, to: $1.width)) }
    }

    func rects(_ range: Range<Int>) -> [CGRect] {
        lines.compactMap { line in
            let part = CTLineGetStringRange(line.line)
            let start = max(range.lowerBound, part.location)
            let end = min(range.upperBound, part.location + part.length)
            guard start < end else { return nil }
            return rect(line, from: CTLineGetOffsetForStringIndex(line.line, start, nil),
                        to: min(line.width, CTLineGetOffsetForStringIndex(line.line, end, nil)))
        }
    }

    private func rect(_ line: Line, from start: CGFloat, to end: CGFloat) -> CGRect {
        CGRect(x: line.origin.x + min(start, end), y: line.origin.y - ascent, width: abs(end - start), height: ascent + descent)
    }

    static func fit(_ translation: DocumentTranslation, in block: DocumentBlock) -> DocumentText {
        DocumentTypesetter(translation, in: block).fit()
    }

    func draw(in context: CGContext, pageHeight: CGFloat, original: (CGContext, CGRect) -> Void) {
        func show(_ line: CTLine, at origin: CGPoint, outlined: Bool) {
            context.textMatrix = .identity
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                let colored = CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
                if outlined, !colored { outline(run, font, at: CGPoint(x: origin.x, y: pageHeight - origin.y), in: context) }
                context.saveGState()
                context.setTextDrawingMode(outlined && colored ? .fill : .invisible)
                context.textPosition = CGPoint(x: origin.x, y: pageHeight - origin.y)
                CTRunDraw(run, context, CFRange())
                context.restoreGState()
            }
        }
        for run in runs {
            if let (source, top) = run.copied {
                let area = CGRect(x: source.minX, y: pageHeight - source.maxY, width: source.width, height: source.height)
                context.saveGState()
                context.translateBy(x: run.origin.x, y: pageHeight - top)
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -area.minX, y: -area.maxY)
                context.clip(to: area)
                original(context, area)
                context.restoreGState()
            }
            show(run.text, at: run.origin, outlined: run.copied == nil)
            for stroke in run.strokes {
                context.fill(CGRect(x: stroke.minX, y: pageHeight - stroke.maxY, width: stroke.width, height: stroke.height))
            }
        }
        guard runs.isEmpty else { return }
        for line in lines { show(line.line, at: line.origin, outlined: true) }
    }

    private func outline(_ run: CTRun, _ font: CTFont, at origin: CGPoint, in context: CGContext) {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &positions)
        for (glyph, position) in zip(glyphs, positions) {
            var place = CGAffineTransform(translationX: origin.x + position.x, y: origin.y + position.y)
            guard let path = CTFontCreatePathForGlyph(font, glyph, &place) else { continue }
            context.addPath(path)
        }
        context.fillPath()
    }
}

struct DocumentTypesetter {
    private let block: DocumentBlock
    private let text: NSString
    private let terms: [DocumentTerm]
    private let sources: [Int?]
    private let reflows: Bool

    private static let lineHeight: CGFloat = 1.1
    private static let reflowLineHeight: CGFloat = 1.3
    private static let singleRowPitch: CGFloat = 1.45
    private static let minimum: CGFloat = 3

    init(_ translation: DocumentTranslation, in block: DocumentBlock) {
        self.block = block
        text = translation.text as NSString
        terms = translation.terms.sorted { $0.target.lowerBound < $1.target.lowerBound }
        reflows = !terms.isEmpty && block.reflows
        var sources = [Int?](repeating: nil, count: text.length)
        var target = 0
        var source = 0
        for term in terms {
            for index in target..<term.target.lowerBound { sources[index] = source + index - target }
            target = term.target.upperBound
            source = term.source.upperBound
        }
        for index in target..<text.length { sources[index] = source + index - target }
        self.sources = sources
    }

    func fit() -> DocumentText {
        let floor = max(block.box.maxY, block.cover.maxY)
        var size = block.size
        if reflows, block.rows.count > 1 {
            let limit = min(block.rect.maxX + block.size * 0.4, block.box.maxX)
            let tight = Attempt(size: size, limit: limit, in: self)
            if tight.bottom(at: tight.preferred) <= floor + 0.5, !tight.broken { return tight.text(at: tight.preferred, raised: 0) }
        }
        while true {
            let attempt = Attempt(size: size, limit: block.box.maxX, in: self)
            let gaps = CGFloat(max(1, attempt.breaks.count - 1))
            let pitch = min(attempt.preferred, max(attempt.least, attempt.preferred - (attempt.bottom(at: attempt.preferred) - floor) / gaps))
            let overflow = attempt.bottom(at: pitch) - floor
            if (overflow <= block.headroom + 0.5 && (!attempt.broken || size < block.size * 0.7)) || size <= Self.minimum {
                return attempt.text(at: pitch, raised: min(max(0, overflow), block.headroom))
            }
            size = max(Self.minimum, size * 0.97)
        }
    }

    private struct Attempt {
        let typesetting: DocumentTypesetter
        let size: CGFloat
        let scale: CGFloat
        let string: NSAttributedString
        let ascent: CGFloat
        let descent: CGFloat
        let typesetter: CTTypesetter
        let breaks: [Range<Int>]
        let broken: Bool
        let preferred: CGFloat
        let least: CGFloat

        init(size: CGFloat, limit: CGFloat, in typesetting: DocumentTypesetter) {
            let block = typesetting.block
            self.typesetting = typesetting
            self.size = size
            scale = size / block.size
            let base = NSMutableAttributedString(string: typesetting.text as String, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: block.bold ? .semibold : .regular),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): block.color.cgColor,
            ])
            let plain = CTLineCreateWithAttributedString(base)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            CTLineGetTypographicBounds(plain, &ascent, &descent, nil)
            self.ascent = ascent
            self.descent = descent
            if typesetting.reflows { typesetting.space(base, plain: plain, scale: scale) }
            string = base
            typesetter = CTTypesetterCreateWithAttributedString(base)
            var breaks: [Range<Int>] = []
            var broken = false
            var start = 0
            while start < typesetting.text.length {
                let width = Double(limit - typesetting.left(of: breaks.count))
                let end = start + max(1, CTTypesetterSuggestLineBreak(typesetter, start, width))
                if end < typesetting.text.length {
                    broken = broken || (DocumentTypesetter.isLetter(typesetting.text.character(at: end - 1))
                        && DocumentTypesetter.isLetter(typesetting.text.character(at: end)))
                }
                breaks.append(start..<end)
                start = end
            }
            self.breaks = breaks
            self.broken = broken
            let natural = (ascent + descent) * DocumentTypesetter.lineHeight
            if typesetting.reflows {
                preferred = block.pitch ?? block.size * DocumentTypesetter.singleRowPitch
                least = min(preferred, size * DocumentTypesetter.reflowLineHeight)
            } else {
                preferred = max(natural, (block.pitch ?? 0) * scale)
                least = natural
            }
        }

        private func baseline(of index: Int, at pitch: CGFloat) -> CGFloat {
            let rows = typesetting.block.rows
            if typesetting.reflows, scale == 1, pitch == preferred, index < rows.count { return rows[index].baseline }
            return rows[0].baseline - (typesetting.block.size - size) * DocumentRow.glyphCenter + pitch * CGFloat(index)
        }

        func bottom(at pitch: CGFloat) -> CGFloat {
            baseline(of: max(0, breaks.count - 1), at: pitch) + descent
        }

        func text(at pitch: CGFloat, raised offset: CGFloat) -> DocumentText {
            let lines = breaks.enumerated().map { index, range in
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: range.lowerBound, length: range.count))
                return DocumentText.Line(
                    line: line,
                    origin: CGPoint(x: typesetting.left(of: index), y: baseline(of: index, at: pitch) - offset),
                    width: CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
                )
            }
            var result = DocumentText(size: size, scale: scale, lines: lines, ascent: ascent, descent: descent)
            guard typesetting.reflows else { return result }
            for (index, line) in lines.enumerated() {
                let copied = typesetting.copied(line, in: breaks[index], scale: scale, string: string)
                let replaced = typesetting.replaced(line, in: breaks[index], scale: scale, string: string)
                result.runs += (copied + replaced).sorted { $0.start < $1.start }
            }
            return result
        }
    }

    private func left(of index: Int) -> CGFloat {
        if reflows { return block.rows[min(index, block.rows.count - 1)].rect.minX }
        return block.rows[0].rect.minX + (index == 0 ? 0 : block.hanging)
    }

    private func segment(at source: Int) -> Int? {
        var low = 0
        var high = block.segments.count
        while low < high {
            let middle = (low + high) / 2
            if block.segments[middle].end <= source { low = middle + 1 } else { high = middle }
        }
        return low < block.segments.count && block.segments[low].start <= source ? low : nil
    }

    private func row(of segment: Int) -> Int {
        block.rows.firstIndex { $0.segments.contains(segment) }!
    }

    private func gap(after segment: Int) -> CGFloat {
        let next = segment + 1
        guard next < block.segments.count, row(of: next) == row(of: segment) else { return 0 }
        return block.segments[next].rect.minX - block.segments[segment].rect.maxX
    }

    private func space(_ string: NSMutableAttributedString, plain: CTLine, scale: CGFloat) {
        func kern(_ width: CGFloat, at index: Int) {
            string.addAttribute(.kern, value: width, range: NSRange(location: index, length: 1))
        }
        func advance(_ index: Int) -> CGFloat {
            CTLineGetOffsetForStringIndex(plain, index + 1, nil) - CTLineGetOffsetForStringIndex(plain, index, nil)
        }
        for (index, source) in sources.enumerated() {
            guard let source else { continue }
            guard let found = segment(at: source) else {
                let previous = segment(at: source - 1)
                let width = previous.map { max(0, gap(after: $0)) } ?? 0
                kern((width > 0 ? width : block.size * 0.25) * scale - advance(index), at: index)
                continue
            }
            let glyph = block.segments[found]
            let share = glyph.rect.width / CGFloat(glyph.end - glyph.start)
            let closes = source == glyph.end - 1 && segment(at: glyph.end) != nil
            kern((share + (closes ? gap(after: found) : 0)) * scale - advance(index), at: index)
        }
        for term in terms where !term.target.isEmpty && segment(at: term.source.upperBound) != nil {
            guard let last = segment(at: term.source.upperBound - 1) else { continue }
            kern(min(max(0, gap(after: last)), block.size * 0.3) * scale, at: term.target.upperBound - 1)
        }
    }

    private func copied(_ line: DocumentText.Line, in range: Range<Int>, scale: CGFloat,
                        string: NSAttributedString) -> [DocumentText.Run] {
        var result: [DocumentText.Run] = []
        var index = range.lowerBound
        while index < range.upperBound {
            guard let source = sources[index], let first = segment(at: source) else {
                index += 1
                continue
            }
            let row = row(of: first)
            var last = first
            var end = index + 1
            while end < range.upperBound, let next = sources[end], next == source + end - index {
                if let found = segment(at: next) {
                    guard block.rows[row].segments.contains(found) else { break }
                    last = found
                }
                end += 1
            }
            let area = block.rows[row]
            let reach = (block.pitch ?? block.size * Self.singleRowPitch) / 2
            let center = area.baseline - block.size * DocumentRow.glyphCenter
            let left = block.segments[first].rect.minX
            let right = block.segments[last].rect.maxX + (end < range.upperBound ? max(0, gap(after: last)) : 0)
            let upper = max(block.cover.minY, center - reach)
            let lower = min(block.cover.maxY, center + reach)
            result.append(DocumentText.Run(
                start: index,
                text: CTLineCreateWithAttributedString(string.attributedSubstring(from: NSRange(location: index, length: end - index))),
                origin: CGPoint(x: line.origin.x + CTLineGetOffsetForStringIndex(line.line, index, nil), y: line.origin.y),
                copied: (CGRect(x: left, y: upper, width: right - left, height: lower - upper), line.origin.y - (area.baseline - upper) * scale)
            ))
            index = end
        }
        return result
    }

    private func replaced(_ line: DocumentText.Line, in range: Range<Int>, scale: CGFloat,
                          string: NSAttributedString) -> [DocumentText.Run] {
        terms.compactMap { term in
            let part = term.target.clamped(to: range)
            guard !part.isEmpty else { return nil }
            let start = CTLineGetOffsetForStringIndex(line.line, part.lowerBound, nil)
            let end = min(line.width, CTLineGetOffsetForStringIndex(line.line, part.upperBound, nil))
            let covered = block.segments.indices.filter {
                block.segments[$0].start < term.source.upperBound && block.segments[$0].end > term.source.lowerBound
            }
            let strokes = covered.allSatisfy { !block.strokes[$0].isEmpty } ? covered.first.map { block.strokes[$0] } ?? [] : []
            return DocumentText.Run(
                start: part.lowerBound,
                text: CTLineCreateWithAttributedString(string.attributedSubstring(from: NSRange(location: part.lowerBound, length: part.count))),
                origin: CGPoint(x: line.origin.x + start, y: line.origin.y),
                strokes: strokes.map {
                    CGRect(x: line.origin.x + start, y: line.origin.y + $0.lowerBound * scale, width: end - start,
                           height: ($0.upperBound - $0.lowerBound) * scale)
                }
            )
        }
    }

    private static func isLetter(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isAlphabetic && !DocumentParagraph.isWide(scalar)
    }
}

struct DocumentPageLayout: Sendable {
    let size: CGSize
    let turn: Int
    let blocks: [DocumentBlock]

    static func upright(_ size: CGSize, turn: Int) -> CGSize {
        turn % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    static func display(from size: CGSize, turn: Int) -> CGAffineTransform {
        let page = upright(size, turn: turn)
        return switch turn {
        case 1: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: page.height, ty: 0)
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: page.width, ty: page.height)
        case 3: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: page.width)
        default: .identity
        }
    }

    init(size: CGSize, turn: Int = 0, paragraphs: [DocumentParagraph], raster: DocumentRaster) {
        self.size = size
        self.turn = turn
        let page = Self.upright(size, turn: turn)
        let bounds = CGRect(origin: .zero, size: page)
        let visible = paragraphs.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.rect.intersection(bounds).isEmpty
        }
        let margin = max(0, visible.map(\.rect.minX).min() ?? 0)
        let right = min(page.width, max(visible.map(\.rect.maxX).max() ?? 0, page.width - margin))
        blocks = DocumentBlock.separated(visible.map {
            DocumentBlock($0, raster: raster, page: page, right: right)
        })
    }

    var channelValue: [String: Any] {
        return [
            "width": size.width, "height": size.height,
            "blocks": blocks.map { block in
                ScreenCaptureService.OCRBlock(text: block.text, rect: displayed(block.rect)).channelValue
            },
        ]
    }

    private func displayed(_ rect: CGRect) -> CGRect {
        let height = Self.upright(size, turn: turn).height
        let box = CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
            .applying(Self.display(from: size, turn: turn))
        return CGRect(x: box.minX, y: size.height - box.maxY, width: box.width, height: box.height)
    }

    func regions(_ translations: [Int: DocumentTranslation]) -> [Int: DocumentRegion] {
        var regions: [Int: DocumentRegion] = [:]
        for (index, block) in blocks.enumerated() {
            guard let translation = translations[index] else { continue }
            let fitted = DocumentText.fit(translation, in: block)
            regions[index] = DocumentRegion(
                bounds: displayed(fitted.bounds),
                source: translation.terms.flatMap { block.source($0.source) }.map(displayed),
                target: translation.terms.flatMap { fitted.rects($0.target) }.map(displayed)
            )
        }
        return regions
    }

    func draw(_ translations: [Int: DocumentTranslation], in context: CGContext, original: (CGContext, CGRect) -> Void) {
        let height = Self.upright(size, turn: turn).height
        let display = Self.display(from: size, turn: turn)
        context.saveGState()
        context.concatenate(display)
        let translated = blocks.enumerated().compactMap { index, block in translations[index].map { (block, $0) } }
        for (block, _) in translated {
            context.setFillColor(block.background.cgColor)
            context.fill(CGRect(x: block.cover.minX, y: height - block.cover.maxY,
                                width: block.cover.width, height: block.cover.height))
        }
        for (block, translation) in translated {
            context.setFillColor(block.color.cgColor)
            DocumentText.fit(translation, in: block).draw(in: context, pageHeight: height) { context, area in
                context.concatenate(display.inverted())
                original(context, area.applying(display))
            }
        }
        context.restoreGState()
    }
}

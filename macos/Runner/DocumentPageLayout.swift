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

struct DocumentParagraph: Sendable {
    var text: String
    var lines: [CGRect]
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
        var word: CGFloat?
        for (index, glyph) in ordered.enumerated() {
            if index > 0 {
                let previous = ordered[index - 1]
                let wide = isWide(previous.text.unicodeScalars.last!) && isWide(glyph.text.unicodeScalars.first!)
                let gap = glyph.rect.minX - previous.rect.maxX
                let space = glyph.spaced || (!wide && !rightToLeft && gap > glyph.rect.height * 0.3)
                if word == nil, space || isWide(glyph.text.unicodeScalars.first!) {
                    word = previous.rect.maxX - ordered[0].rect.minX
                }
                if space { text += " " }
            }
            text += glyph.text
        }
        let sizes = glyphs.map(\.size).sorted()
        let colors = Dictionary(grouping: glyphs, by: \.color)
        let rect = glyphs.dropFirst().reduce(glyphs[0].rect) { $0.union($1.rect) }
        return DocumentParagraph(
            text: text, lines: [rect], size: sizes[sizes.count / 2],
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

    static let tolerance = 24
    static let solid = 0.98
}

struct DocumentBlock: Sendable {
    let text: String
    let rect: CGRect
    let firstLine: CGRect
    let hanging: CGFloat
    let size: CGFloat
    let bold: Bool
    let color: DocumentColor
    let background: DocumentColor
    let cover: CGRect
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
                if value >= DocumentRaster.solid || (offset >= 0 && value == 0) {
                    return CGFloat(origin + offset * direction)
                }
            }
            return CGFloat(origin + reach * direction)
        }
        let top = max(0, edge(from: bounds.minY, by: -1, reach: step * 2) { raster.ink(row: $0, columns, on: background) } + 1)
        let bottom = min(CGFloat(raster.height),
                         edge(from: bounds.maxY, by: 1, reach: step * 2) { raster.ink(row: $0, columns, on: background) })
        let rows = Int(top)...max(Int(top), Int(bottom) - 1)
        let left = max(0, edge(from: bounds.minX, by: -1, reach: step) { raster.ink(column: $0, rows, on: background) } + 1)
        let trailing = min(CGFloat(raster.width),
                           edge(from: bounds.maxX, by: 1, reach: step) { raster.ink(column: $0, rows, on: background) })
        let cover = CGRect(x: left / scale, y: top / scale, width: (trailing - left) / scale, height: (bottom - top) / scale)

        let limit = Int(max(right, rect.maxX) * scale)
        let blocked = (Int(trailing)...max(Int(trailing), limit)).first { raster.ink(column: $0, rows, on: background) > 0 }
        let boxRight = blocked.map { max(rect.maxX, CGFloat($0) / scale - size * 0.4) } ?? max(right, rect.maxX)
        let span = Int(left)...max(Int(left), min(raster.width - 1, Int(boxRight * scale)))
        let floor = Int(max(page.height * 0.96, cover.maxY) * scale)
        let obstacle = (Int(bottom)...max(Int(bottom), floor)).first { raster.ink(row: $0, span, on: background) > 0 }
        let boxBottom = obstacle.map { max(cover.maxY, CGFloat($0) / scale - size * 0.3) } ?? CGFloat(floor) / scale

        text = paragraph.text
        self.rect = rect
        firstLine = paragraph.lines[0]
        hanging = paragraph.lines.count > 1 ? paragraph.lines[1].minX - paragraph.lines[0].minX : 0
        self.size = size
        bold = paragraph.bold
        color = paragraph.color ?? raster.foreground(in: rect, on: background)
        self.background = background
        self.cover = cover
        box = CGRect(x: rect.minX, y: cover.minY, width: boxRight - rect.minX, height: boxBottom - cover.minY)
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

    let size: CGFloat
    let lines: [Line]
    let bottom: CGFloat

    static let lineHeight: CGFloat = 1.1
    private static let minimum: CGFloat = 3
    private static let baselineRatio: CGFloat = 0.77

    static func fit(_ text: String, in block: DocumentBlock) -> DocumentText {
        var size = block.size
        while true {
            let (candidate, broken) = layout(text, size: size, in: block)
            let fits = candidate.bottom <= max(block.box.maxY, block.cover.maxY) + 0.5
            if (fits && (!broken || size < block.size * 0.7)) || size <= minimum { return candidate }
            size = max(minimum, size * 0.95)
        }
    }

    private static func layout(_ text: String, size: CGFloat, in block: DocumentBlock) -> (DocumentText, broken: Bool) {
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: block.bold ? .semibold : .regular),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): block.color.cgColor,
        ])
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), &ascent, &descent, nil)
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let string = text as NSString
        let first = block.firstLine.minX
        let rest = first + block.hanging
        var baseline = block.firstLine.minY + block.firstLine.height * baselineRatio * size / block.size
        var lines: [Line] = []
        var start = 0
        var broken = false
        while start < string.length {
            let x = lines.isEmpty ? first : rest
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(block.box.maxX - x)))
            let end = start + count
            if end < string.length {
                broken = broken || (isLetter(string.character(at: end - 1)) && isLetter(string.character(at: end)))
            }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
            lines.append(Line(line: line, origin: CGPoint(x: x, y: baseline), width: width))
            baseline += (ascent + descent) * lineHeight
            start = end
        }
        let bottom = (lines.last?.origin.y ?? block.firstLine.maxY) + descent
        return (DocumentText(size: size, lines: lines, bottom: bottom), broken)
    }

    private static func isLetter(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isAlphabetic && !DocumentParagraph.isWide(scalar)
    }

    func draw(in context: CGContext, pageHeight: CGFloat) {
        context.textMatrix = .identity
        for line in lines {
            context.textPosition = CGPoint(x: line.origin.x, y: pageHeight - line.origin.y)
            CTLineDraw(line.line, context)
        }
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
        let height = Self.upright(size, turn: turn).height
        let transform = Self.display(from: size, turn: turn)
        return [
            "width": size.width, "height": size.height,
            "blocks": blocks.map { block in
                let rect = block.rect
                let box = CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height).applying(transform)
                return ScreenCaptureService.OCRBlock(
                    text: block.text,
                    rect: CGRect(x: box.minX, y: size.height - box.maxY, width: box.width, height: box.height)
                ).channelValue
            },
        ]
    }

    func draw(_ texts: [Int: String], in context: CGContext) {
        let height = Self.upright(size, turn: turn).height
        context.saveGState()
        context.concatenate(Self.display(from: size, turn: turn))
        let translated = blocks.enumerated().compactMap { index, block in texts[index].map { (block, $0) } }
        for (block, _) in translated {
            context.setFillColor(block.background.cgColor)
            context.fill(CGRect(x: block.cover.minX, y: height - block.cover.maxY,
                                width: block.cover.width, height: block.cover.height))
        }
        for (block, text) in translated {
            DocumentText.fit(text, in: block).draw(in: context, pageHeight: height)
        }
        context.restoreGState()
    }
}

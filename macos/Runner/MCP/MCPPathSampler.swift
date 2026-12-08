import Foundation

enum MCPPathSampler {
    static func sample(path: String, stepPx: Int = AppConstants.mcpDragDefaultStep) throws(MCPRequestError) -> [[CGPoint]] {
        var parser = Parser(path: path, strokes: try Strokes(stepPx: stepPx))
        return try parser.sample()
    }

    static func straightLine(
        fromX: Double, fromY: Double, toX: Double, toY: Double, stepPx: Int = AppConstants.mcpDragDefaultStep
    ) throws(MCPRequestError) -> [[CGPoint]] {
        var strokes = try Strokes(stepPx: stepPx)
        let from = CGPoint(x: fromX, y: fromY)
        try strokes.begin(at: from)
        try strokes.line(from: from, to: CGPoint(x: toX, y: toY))
        try strokes.finish()
        return strokes.completed
    }

    private enum Command: Character {
        case move = "M"
        case line = "L"
        case horizontal = "H"
        case vertical = "V"
        case quadratic = "Q"
        case smoothQuadratic = "T"
        case cubic = "C"
        case smoothCubic = "S"
        case arc = "A"
        case close = "Z"
    }

    private enum Control {
        case quadratic(CGPoint)
        case cubic(CGPoint)
    }

    private struct Parser {
        private var reader: Reader
        private var strokes: Strokes
        private var current = CGPoint.zero
        private var start: CGPoint?
        private var previousControl: Control?

        init(path: String, strokes: Strokes) {
            reader = Reader(path)
            self.strokes = strokes
        }

        mutating func sample() throws(MCPRequestError) -> [[CGPoint]] {
            var implicitCommand: (command: Command, relative: Bool)?
            while reader.hasMore {
                let offset = reader.offset
                let explicit = reader.command()
                guard start != nil || explicit?.command == .move else {
                    throw .invalidArgument(AppConstants.mcpDragStartMessage(at: offset))
                }
                guard let (command, relative) = explicit ?? implicitCommand,
                      explicit != nil || reader.startsArguments else {
                    throw .invalidArgument(AppConstants.mcpDragCommandMessage(reader.character, at: offset))
                }
                try trace(command, relative: relative, allowsComma: explicit == nil)
                implicitCommand = command == .close ? nil : (command == .move ? .line : command, relative)
            }
            try strokes.finish()
            guard !strokes.completed.isEmpty else {
                throw .invalidArgument(AppConstants.mcpDragStartMessage(at: reader.offset))
            }
            return strokes.completed
        }

        private mutating func trace(
            _ command: Command, relative: Bool, allowsComma: Bool
        ) throws(MCPRequestError) {
            let origin = relative ? current : .zero
            let lastControl = previousControl
            previousControl = nil

            if command != .move, strokes.isEmpty { try strokes.begin(at: current) }
            let end: CGPoint
            switch command {
            case .move:
                try strokes.finish()
                end = try reader.point(relativeTo: origin, allowsComma: allowsComma)
                start = end
                try strokes.begin(at: end)
            case .line:
                end = try reader.point(relativeTo: origin, allowsComma: allowsComma)
                try strokes.line(from: current, to: end)
            case .horizontal:
                end = CGPoint(x: try origin.x + reader.number(allowsComma: allowsComma), y: current.y)
                try strokes.line(from: current, to: end)
            case .vertical:
                end = CGPoint(x: current.x, y: try origin.y + reader.number(allowsComma: allowsComma))
                try strokes.line(from: current, to: end)
            case .quadratic, .smoothQuadratic:
                let control: CGPoint
                if command == .quadratic {
                    control = try reader.point(relativeTo: origin, allowsComma: allowsComma)
                    end = try reader.point(relativeTo: origin)
                } else {
                    if case .quadratic(let point) = lastControl {
                        control = reflected(point, about: current)
                    } else {
                        control = current
                    }
                    end = try reader.point(relativeTo: origin, allowsComma: allowsComma)
                }
                try strokes.bezier([current, control, end])
                previousControl = .quadratic(control)
            case .cubic, .smoothCubic:
                let first: CGPoint
                let second: CGPoint
                if command == .cubic {
                    first = try reader.point(relativeTo: origin, allowsComma: allowsComma)
                    second = try reader.point(relativeTo: origin)
                } else {
                    if case .cubic(let point) = lastControl {
                        first = reflected(point, about: current)
                    } else {
                        first = current
                    }
                    second = try reader.point(relativeTo: origin, allowsComma: allowsComma)
                }
                end = try reader.point(relativeTo: origin)
                try strokes.bezier([current, first, second, end])
                previousControl = .cubic(second)
            case .arc:
                let radiusX = abs(try reader.number(allowsComma: allowsComma))
                let radiusY = abs(try reader.number())
                let rotation = try reader.number()
                let large = try reader.flag(requiresSeparator: true)
                let sweep = try reader.flag()
                end = try reader.point(relativeTo: origin)
                guard isFinite(end) else { throw .invalidArgument(AppConstants.mcpDragNonFiniteMessage) }
                if current != end {
                    if radiusX == 0 || radiusY == 0 {
                        try strokes.line(from: current, to: end)
                    } else {
                        let arc = try Arc(
                            from: current, to: end, radiusX: radiusX, radiusY: radiusY,
                            rotation: rotation, large: large, sweep: sweep
                        )
                        try strokes.arc(arc, from: current, to: end, lower: 0, upper: arc.angle)
                    }
                }
            case .close:
                guard let start else { throw .invalidArgument(AppConstants.mcpDragStartMessage(at: reader.offset)) }
                end = start
                if current != end { try strokes.line(from: current, to: end) }
                try strokes.finish()
            }
            current = end
        }
    }

    private struct Reader {
        private let path: String
        private let bytes: String.UTF8View
        private var index: String.Index

        init(_ path: String) {
            self.path = path
            bytes = path.utf8
            index = bytes.startIndex
        }

        private var next: UInt8? { index == bytes.endIndex ? nil : bytes[index] }

        var offset: Int { bytes.distance(from: bytes.startIndex, to: index) }
        var character: Character { path[index] }

        var startsArguments: Bool {
            guard let next else { return false }
            return (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(next)
                || next == UInt8(ascii: "+") || next == UInt8(ascii: "-") || next == UInt8(ascii: ".") || next == UInt8(ascii: ",")
        }

        var hasMore: Bool {
            mutating get {
                skipWhitespace()
                return next != nil
            }
        }

        mutating func command() -> (command: Command, relative: Bool)? {
            guard let byte = next else { return nil }
            let relative = (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
            let uppercase = relative ? byte - (UInt8(ascii: "a") - UInt8(ascii: "A")) : byte
            guard let command = Command(rawValue: Character(UnicodeScalar(uppercase))) else { return nil }
            bytes.formIndex(after: &index)
            return (command, relative)
        }

        mutating func point(relativeTo origin: CGPoint, allowsComma: Bool = true) throws(MCPRequestError) -> CGPoint {
            let x = try number(allowsComma: allowsComma)
            let y = try number()
            return CGPoint(x: origin.x + x, y: origin.y + y)
        }

        mutating func number(allowsComma: Bool = true) throws(MCPRequestError) -> Double {
            consumeSeparator(allowsComma: allowsComma)
            let start = index
            let numberOffset = offset
            consumeSign()
            let integer = consumeDigits()
            let fraction = consume(UInt8(ascii: ".")) && consumeDigits()
            guard integer || fraction else { throw .invalidArgument(AppConstants.mcpDragNumberMessage(at: numberOffset)) }
            if consume(UInt8(ascii: "e")) || consume(UInt8(ascii: "E")) {
                consumeSign()
                guard consumeDigits() else { throw .invalidArgument(AppConstants.mcpDragNumberMessage(at: numberOffset)) }
            }
            guard let value = Double(String(decoding: bytes[start..<index], as: UTF8.self)), value.isFinite else {
                throw .invalidArgument(AppConstants.mcpDragNumberMessage(at: numberOffset))
            }
            return value
        }

        mutating func flag(requiresSeparator: Bool = false) throws(MCPRequestError) -> Bool {
            let separated = consumeSeparator(allowsComma: true)
            guard !requiresSeparator || separated else { throw .invalidArgument(AppConstants.mcpDragFlagMessage(at: offset)) }
            if consume(UInt8(ascii: "0")) { return false }
            if consume(UInt8(ascii: "1")) { return true }
            throw .invalidArgument(AppConstants.mcpDragFlagMessage(at: offset))
        }

        @discardableResult
        private mutating func consumeSeparator(allowsComma: Bool) -> Bool {
            let start = index
            skipWhitespace()
            if allowsComma && consume(UInt8(ascii: ",")) { skipWhitespace() }
            return index != start
        }

        private mutating func skipWhitespace() {
            while let byte = next, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C {
                bytes.formIndex(after: &index)
            }
        }

        private mutating func consumeSign() {
            if consume(UInt8(ascii: "-")) { return }
            _ = consume(UInt8(ascii: "+"))
        }

        private mutating func consumeDigits() -> Bool {
            let start = index
            while let byte = next, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
                bytes.formIndex(after: &index)
            }
            return index != start
        }

        private mutating func consume(_ byte: UInt8) -> Bool {
            guard next == byte else { return false }
            bytes.formIndex(after: &index)
            return true
        }
    }

    private struct Strokes {
        private(set) var completed: [[CGPoint]] = []
        private var stroke: [CGPoint] = []
        private var count = 0
        private let step: Double

        var isEmpty: Bool { stroke.isEmpty }

        init(stepPx: Int) throws(MCPRequestError) {
            guard AppConstants.mcpDragStepRange.contains(stepPx) else {
                throw .invalidArgument(AppConstants.mcpDragInvalidStepMessage)
            }
            step = Double(stepPx)
        }

        mutating func begin(at point: CGPoint) throws(MCPRequestError) {
            guard completed.count < AppConstants.mcpDragMaxStrokes else { throw .invalidArgument(AppConstants.mcpDragStrokeLimitMessage) }
            try append(point)
        }

        mutating func finish() throws(MCPRequestError) {
            guard !stroke.isEmpty else { return }
            guard stroke.count >= 2 else {
                throw .invalidArgument(AppConstants.mcpDragMissingSegmentMessage(stroke: completed.count + 1))
            }
            completed.append(stroke)
            stroke = []
        }

        mutating func line(from start: CGPoint, to end: CGPoint) throws(MCPRequestError) {
            let chord = try boundedChord(from: start, to: end)
            let segments = max(1, Int(ceil(chord / step)))
            for index in 1..<segments {
                let progress = Double(index) / Double(segments)
                try append(CGPoint(x: start.x + (end.x - start.x) * progress, y: start.y + (end.y - start.y) * progress))
            }
            try append(end)
        }

        mutating func bezier(_ points: [CGPoint]) throws(MCPRequestError) {
            let end = points[points.count - 1]
            let chord = try boundedChord(from: points[0], to: end)
            guard points.allSatisfy(MCPPathSampler.isFinite) else { throw .invalidArgument(AppConstants.mcpDragNonFiniteMessage) }
            let length = zip(points, points.dropFirst()).reduce(0.0) { total, pair in
                total + distance(pair.0, pair.1)
            }
            guard length.isFinite else { throw .invalidArgument(AppConstants.mcpDragNonFiniteMessage) }
            if length <= step, length - chord <= step / 8 {
                try append(end)
                return
            }
            var row = points
            var left = [row[0]]
            var right = [end]
            while row.count > 1 {
                row = zip(row, row.dropFirst()).map { midpoint($0.0, $0.1) }
                left.append(row[0])
                right.append(row[row.count - 1])
            }
            right.reverse()
            guard left != points, right != points else { throw .invalidArgument(AppConstants.mcpDragSubdivisionMessage) }
            try bezier(left)
            try bezier(right)
        }

        mutating func arc(
            _ arc: Arc, from start: CGPoint, to end: CGPoint, lower: Double, upper: Double
        ) throws(MCPRequestError) {
            _ = try boundedChord(from: start, to: end)
            let span = abs(upper - lower)
            let middle = (lower + upper) / 2
            let maxRadius = max(arc.radiusX, arc.radiusY)
            let speedLimit = min(maxRadius, arc.speed(at: middle) + maxRadius * (span / 4))
            if span <= .pi / 2, span * speedLimit <= step, maxRadius * (span * span / 8) <= step / 4 {
                try append(end)
                return
            }
            guard middle != lower, middle != upper else { throw .invalidArgument(AppConstants.mcpDragSubdivisionMessage) }
            let point = arc.point(at: middle)
            try self.arc(arc, from: start, to: point, lower: lower, upper: middle)
            try self.arc(arc, from: point, to: end, lower: middle, upper: upper)
        }

        private func boundedChord(from start: CGPoint, to end: CGPoint) throws(MCPRequestError) -> Double {
            guard isFinite(start), isFinite(end) else { throw .invalidArgument(AppConstants.mcpDragNonFiniteMessage) }
            let chord = distance(start, end)
            guard chord.isFinite else { throw .invalidArgument(AppConstants.mcpDragNonFiniteMessage) }
            guard chord <= step * Double(AppConstants.mcpDragMaxPoints - count) else { throw .invalidArgument(AppConstants.mcpDragPointLimitMessage) }
            return chord
        }

        private mutating func append(_ point: CGPoint) throws(MCPRequestError) {
            guard isFinite(point) else { throw .invalidArgument(AppConstants.mcpDragNonFiniteMessage) }
            guard count < AppConstants.mcpDragMaxPoints else { throw .invalidArgument(AppConstants.mcpDragPointLimitMessage) }
            stroke.append(point)
            count += 1
        }
    }

    private struct Arc {
        let radiusX: Double
        let radiusY: Double
        let angle: Double
        private let start: CGPoint
        private let startAngle: Double
        private let cosRotation: Double
        private let sinRotation: Double

        init(
            from start: CGPoint, to end: CGPoint, radiusX: Double, radiusY: Double,
            rotation: Double, large: Bool, sweep: Bool
        ) throws(MCPRequestError) {
            self.start = start
            let radians = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
            cosRotation = cos(radians)
            sinRotation = sin(radians)
            let halfX = start.x / 2 - end.x / 2
            let halfY = start.y / 2 - end.y / 2
            let x = (cosRotation * halfX + sinRotation * halfY) / radiusX
            let y = (-sinRotation * halfX + cosRotation * halfY) / radiusY
            let chord = hypot(x, y)
            let scale = max(1, chord)
            self.radiusX = radiusX * scale
            self.radiusY = radiusY * scale
            guard chord > 0, self.radiusX.isFinite, self.radiusY.isFinite else {
                throw .invalidArgument(AppConstants.mcpDragArcMessage)
            }

            let unitChord = min(chord, 1)
            let centerOffset = (large == sweep ? -1.0 : 1.0) * sqrt(1 - unitChord * unitChord)
            startAngle = atan2(y / scale + x / chord * centerOffset, x / scale - y / chord * centerOffset)
            let shortAngle = 2 * asin(unitChord)
            angle = (sweep ? 1 : -1) * (large ? 2 * .pi - shortAngle : shortAngle)
        }

        func point(at offset: Double) -> CGPoint {
            let middleAngle = startAngle + offset / 2
            let displacement = 2 * sin(offset / 2)
            let x = radiusX * (-sin(middleAngle) * displacement)
            let y = radiusY * (cos(middleAngle) * displacement)
            return CGPoint(x: start.x + cosRotation * x - sinRotation * y, y: start.y + sinRotation * x + cosRotation * y)
        }

        func speed(at offset: Double) -> Double {
            let angle = startAngle + offset
            return hypot(radiusX * sin(angle), radiusY * cos(angle))
        }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }

    private static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: a.x / 2 + b.x / 2, y: a.y / 2 + b.y / 2)
    }

    private static func reflected(_ point: CGPoint, about center: CGPoint) -> CGPoint {
        CGPoint(x: center.x + (center.x - point.x), y: center.y + (center.y - point.y))
    }

    private static func isFinite(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
    }
}

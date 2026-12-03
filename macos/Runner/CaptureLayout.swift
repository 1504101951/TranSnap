import AppKit

@MainActor
enum CaptureLayout {
    static func resultFrame(pixels: NSSize, scale: CGFloat, visible: NSRect) -> NSRect {
        let logical = NSSize(width: pixels.width / scale, height: pixels.height / scale)
        let available = NSWindow.contentRect(forFrameRect: visible, styleMask: AppConstants.captureResultWindowStyle).size
        let reservedWidth = AppConstants.resultWindowCanvasPadding * 2
        let reservedHeight = AppConstants.resultWindowCanvasPadding * 2 + AppConstants.resultWindowBarHeight
        let fit = min(1, min((available.width - reservedWidth) / logical.width,
                             (available.height - reservedHeight) / logical.height))
        let contentSize = NSSize(
            width: min(available.width, max(logical.width * fit + reservedWidth, AppConstants.recordingResultMinimumSize.width)),
            height: min(available.height, max(logical.height * fit + reservedHeight, AppConstants.recordingResultMinimumSize.height)))
        let frame = NSWindow.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: AppConstants.captureResultWindowStyle)
        let size = NSSize(width: min(visible.width, frame.width), height: min(visible.height, frame.height))
        return NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    static func controlOrigin(visible: NSRect, size: NSSize) -> NSPoint {
        NSPoint(x: max(visible.minX, visible.maxX - size.width - AppConstants.captureControlGap),
                y: visible.minY + AppConstants.captureControlGap)
    }

    static func scrollPreviewFrame(size: NSSize, control: NSRect, visible: NSRect) -> NSRect {
        let x = min(max(control.maxX - size.width, visible.minX), visible.maxX - size.width)
        let y = min(control.maxY + AppConstants.captureControlGap, visible.maxY - size.height)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    static func hintFrame(outside: NSSize, inside: NSSize, selection: NSRect, visible: NSRect, avoiding: [NSRect]) -> NSRect {
        let gap = AppConstants.captureControlGap
        let width = outside.width
        let height = outside.height
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(max(value, low), high) }
        let candidates = [
            NSRect(x: clamp(selection.midX - width / 2, visible.minX, visible.maxX - width), y: selection.maxY + gap,
                   width: width, height: height),
            NSRect(x: clamp(selection.midX - width / 2, visible.minX, visible.maxX - width), y: selection.minY - gap - height,
                   width: width, height: height),
            NSRect(x: selection.minX - gap - width, y: clamp(selection.midY - height / 2, visible.minY, visible.maxY - height),
                   width: width, height: height),
            NSRect(x: selection.maxX + gap, y: clamp(selection.midY - height / 2, visible.minY, visible.maxY - height),
                   width: width, height: height),
        ]
        for candidate in candidates.map({ NSRect(x: $0.minX.rounded(), y: $0.minY.rounded(), width: $0.width, height: $0.height) }) where visible.contains(candidate)
            && !avoiding.contains(where: { $0.intersects(candidate) }) {
            return candidate
        }
        let maxX = max(visible.minX, visible.maxX - inside.width)
        let maxY = max(visible.minY, visible.maxY - inside.height)
        return NSRect(
            x: min(max((selection.midX - inside.width / 2).rounded(), visible.minX), maxX),
            y: min(max((selection.midY - inside.height / 2).rounded(), visible.minY), maxY),
            width: inside.width,
            height: inside.height
        )
    }

    static func formattedDuration(_ seconds: Double) -> String {
        let total = Int(floor(max(0, seconds.isFinite ? seconds : 0)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func resultTitle(image: Bool, width: Int?, height: Int?, duration: Double?) -> String {
        guard let width, let height else { return image ? "长截图结果" : "录制结果" }
        if image { return "长截图 · \(width) × \(height)" }
        return "录制 · \(formattedDuration(duration ?? 0)) · \(width) × \(height)"
    }

    static func resultMinimumSize(image: Bool) -> NSSize {
        image ? AppConstants.longScreenshotResultMinimumSize : AppConstants.recordingResultMinimumSize
    }
}

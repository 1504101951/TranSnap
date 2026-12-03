import AppKit

enum CaptureSources {
    static func ordered(_ sources: [[String: Any]], preferredApplicationID: String?) -> [[String: Any]] {
        sources.sorted { lhs, rhs in
            let left = lhs["applicationID"] as! String, right = rhs["applicationID"] as! String
            if left == preferredApplicationID { return true }
            if right == preferredApplicationID { return false }
            let order = (lhs["name"] as! String).localizedStandardCompare(rhs["name"] as! String)
            return order == .orderedSame ? left < right : order == .orderedAscending
        }
    }

    static func iconPNG(_ image: NSImage?) -> Data? {
        guard let image, let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: 32, height: 32))
        image.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32), from: .zero, operation: .copy, fraction: 1)
        return bitmap.representation(using: .png, properties: [:])
    }

    static func pixelSize(points: CGSize, scale: CGFloat, video: Bool) -> (width: Int, height: Int) {
        var width = Int((points.width * scale).rounded(video ? .down : .toNearestOrAwayFromZero))
        var height = Int((points.height * scale).rounded(video ? .down : .toNearestOrAwayFromZero))
        if video { width -= width % 2; height -= height % 2 }
        return (width, height)
    }

    static func videoSourceRect(origin: CGPoint, width: Int, height: Int, scale: CGFloat) -> CGRect {
        CGRect(origin: origin, size: CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale))
    }

    static func targetFrame(display: CGRect, crop: CGRect) -> CGRect {
        CGRect(x: display.minX + crop.minX, y: display.minY + crop.minY, width: crop.width, height: crop.height)
    }
}

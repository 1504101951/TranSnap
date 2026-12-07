import AppKit
final class Board: NSView {
    let palette: [NSColor] = [NSColor(srgbRed: 0.17, green: 0.17, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.90, green: 0.27, blue: 0.27, alpha: 1), NSColor(srgbRed: 0.98, green: 0.68, blue: 0.13, alpha: 1), NSColor(srgbRed: 0.22, green: 0.66, blue: 0.38, alpha: 1), NSColor(srgbRed: 0.24, green: 0.49, blue: 0.93, alpha: 1), NSColor(srgbRed: 0.40, green: 0.30, blue: 0.80, alpha: 1)]
    var current = 0, strokes: [(Int, [CGPoint])] = []
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func swatch(_ i: Int) -> CGRect { CGRect(x: bounds.midX - 180 + CGFloat(i) * 60 + 10, y: bounds.maxY - 54, width: 40, height: 40) }
    override func mouseDown(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil)
        if let i = palette.indices.first(where: { swatch($0).insetBy(dx: -6, dy: -6).contains(p) }) { current = i } else { strokes.append((current, [p])) }
        needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); if !strokes.isEmpty { strokes[strokes.count - 1].1.append(p); needsDisplay = true } }
    override func draw(_ r: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        for (c, ps) in strokes { let b = NSBezierPath(); b.lineWidth = 7; b.lineCapStyle = .round; b.lineJoinStyle = .round; b.move(to: ps[0]); ps.dropFirst().forEach { b.line(to: $0) }; if ps.count == 1 { b.line(to: ps[0]) }; palette[c].setStroke(); b.stroke() }
        for i in palette.indices { palette[i].setFill(); NSBezierPath(ovalIn: swatch(i)).fill(); if i == current { let o = NSBezierPath(ovalIn: swatch(i).insetBy(dx: -5, dy: -5)); o.lineWidth = 3; palette[i].setStroke(); o.stroke() } }
    }
    override func isAccessibilityElement() -> Bool { false }
}
let app = NSApplication.shared; app.setActivationPolicy(.regular); app.appearance = NSAppearance(named: .aqua)
let h = NSScreen.screens[0].frame.height
let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
w.title = "画板"; w.contentView = Board(); w.setFrame(CGRect(x: 290, y: h - 108 - 640, width: 620, height: 640), display: true); w.makeKeyAndOrderFront(nil); app.activate()
app.run()

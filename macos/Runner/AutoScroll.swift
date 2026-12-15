import AppKit
import ApplicationServices

struct AutoScrollKeys {
    private static let downKey: CGKeyCode = 125
    private static let upKey: CGKeyCode = 126

    let pid: pid_t
    private var last = 0

    init(pid: pid_t) { self.pid = pid }

    mutating func scroll(presses: Int) -> Bool {
        guard press(Self.downKey, count: presses) else { return false }
        last = presses
        return true
    }

    func rewind() -> Bool { press(Self.upKey, count: last) }

    private func press(_ key: CGKeyCode, count: Int) -> Bool {
        for _ in 0..<count {
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
            SyntheticEvent.mark(down)
            SyntheticEvent.mark(up)
            down.postToPid(pid)
            up.postToPid(pid)
        }
        return true
    }
}

final class AutoScrollTarget {
    private let bar: AXUIElement

    static func sourceProcess(at point: CGPoint, excludedWindowIDs: Set<CGWindowID> = []) -> pid_t? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let owner = windows.first { info in
            let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            guard info[kCGWindowLayer as String] as? Int == 0,
                  !excludedWindowIDs.contains(number),
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return rect.contains(point)
        }
        return owner?[kCGWindowOwnerPID as String] as? pid_t
    }

    init?(point: CGPoint, excludedWindowIDs: Set<CGWindowID> = []) {
        guard let pid = Self.sourceProcess(at: point, excludedWindowIDs: excludedWindowIDs) else { return nil }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(pid), Float(point.x), Float(point.y), &hit) == .success,
              var current = hit else { return nil }
        for _ in 0..<30 {
            if AXAttribute.string(current, kAXRoleAttribute) == kAXScrollAreaRole as String,
               let bar = AXAttribute.element(current, kAXVerticalScrollBarAttribute) {
                var settable = DarwinBoolean(false)
                guard AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &settable) == .success,
                      settable.boolValue else { return nil }
                self.bar = bar
                return
            }
            guard let parent = AXAttribute.element(current, kAXParentAttribute) else { return nil }
            current = parent
        }
        return nil
    }

    var value: Double? { (AXAttribute.value(bar, kAXValueAttribute) as? NSNumber)?.doubleValue }

    func set(_ value: Double) -> Bool {
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: min(1, max(0, value)))) == .success
    }
}

import Carbon
import Cocoa
import FlutterMacOS

final class ShortcutRecorder {
    private var monitor: Any?
    private var pendingResult: FlutterResult?
    var setHotKeyInterceptor: (((SelectionMonitor.HotKeyBinding) -> Void)?) -> Void = { _ in }

    private static let specialKeyLabels: [UInt16: String] = [
        36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 76: "Enter",
        115: "Home", 116: "Page Up", 117: "⌦", 119: "End", 121: "Page Down",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static let keyNameLabels: [String: String] = [
        "Minus": "-", "Equal": "=", "BracketLeft": "[", "BracketRight": "]",
        "Backslash": "\\", "Semicolon": ";", "Quote": "'", "Comma": ",",
        "Period": ".", "Slash": "/", "Backquote": "`",
    ]

    static func label(for keyCode: UInt16, fallback: String?) -> String {
        if let special = specialKeyLabels[keyCode] {
            return special
        }
        if let name = AppConstants.shortcutKeyNames[keyCode] {
            if name.hasPrefix("Digit"), name.count == 6 {
                return String(name.dropFirst(5))
            }
            if name.hasPrefix("Key"), name.count == 4 {
                return String(name.dropFirst(3))
            }
            if let symbol = keyNameLabels[name] {
                return symbol
            }
        }
        return fallback?.uppercased() ?? ""
    }

    func record(isWindowKey: @escaping () -> Bool, result: @escaping FlutterResult) {
        finish(nil)
        pendingResult = result
        setHotKeyInterceptor { [weak self] binding in
            let preferences = AppPreferences.current
            let purpose = GlobalHotKey.allCases.first { ShortcutNames.binding(preferences[$0.preferenceKey]) == binding }
            let label = purpose.flatMap { (preferences[$0.preferenceKey] as? [String: Any])?["label"] as? String } ?? ""
            self?.finish(ShortcutNames.shortcut(binding, label: label))
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, isWindowKey() else { return event }
            if event.keyCode == AppConstants.escapeKeyCode {
                self.finish(nil)
                return nil
            }
            let flags = event.modifierFlags
            let modifiers: UInt32 = (flags.contains(.command) ? UInt32(cmdKey) : 0)
                | (flags.contains(.shift) ? UInt32(shiftKey) : 0)
                | (flags.contains(.option) ? UInt32(optionKey) : 0)
                | (flags.contains(.control) ? UInt32(controlKey) : 0)
            do {
                try SelectionMonitor.validateShortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers)
                let label = Self.label(for: event.keyCode, fallback: event.charactersIgnoringModifiers)
                self.finish(ShortcutNames.shortcut(
                    SelectionMonitor.HotKeyBinding(keyCode: UInt32(event.keyCode), modifiers: modifiers), label: label))
            } catch {
                self.finish(FlutterError(code: AppConstants.shortcutInvalidError, message: error.localizedDescription, details: nil))
            }
            return nil
        }
    }

    func finish(_ value: Any?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        setHotKeyInterceptor(nil)
        let result = pendingResult
        pendingResult = nil
        result?(value)
    }

    deinit { finish(nil) }
}

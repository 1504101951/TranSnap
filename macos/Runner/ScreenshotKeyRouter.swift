import Carbon
import Cocoa

final class ScreenshotKeyRouter {
    private var localKeys: Any?
    private var globalKeyTap: CFMachPort?
    private var globalKeySource: CFRunLoopSource?
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onTapUnavailable: (() -> Void)?

    static func toolbarSlot(for binding: SelectionMonitor.HotKeyBinding) -> (modifiers: Int, digit: Int)? {
        guard let keyCode = UInt16(exactly: binding.keyCode),
              let slot = AppConstants.screenshotToolbarSlotKeyCodes.firstIndex(of: keyCode),
              binding.modifiers & UInt32(shiftKey) == 0 else { return nil }
        let modifiers = AppConstants.shortcutModifierNames.reduce(0) { total, item in
            binding.modifiers & item.carbon != 0 ? total | item.bit : total
        }
        return (modifiers, slot + 1)
    }

    static func filter(_ event: CGEvent, onKeyEvent: ((NSEvent) -> Bool)?) -> CGEvent? {
        guard let key = NSEvent(cgEvent: event), onKeyEvent?(key) == true else {
            return event
        }
        return nil
    }

    func install(frozenScreen: Bool) {
        remove()
        localKeys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            if self?.onKeyEvent?(event) == true { return nil }
            return event
        }
        guard frozenScreen else { return }
        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue | CGEventMask(1) << CGEventType.keyUp.rawValue
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, pointer in
                guard let pointer else { return Unmanaged.passUnretained(event) }
                let router = Unmanaged<ScreenshotKeyRouter>.fromOpaque(pointer).takeUnretainedValue()
                if type == .tapDisabledByTimeout {
                    if let tap = router.globalKeyTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown || type == .keyUp else { return Unmanaged.passUnretained(event) }
                return ScreenshotKeyRouter.filter(event, onKeyEvent: router.onKeyEvent).map(Unmanaged.passUnretained)
            }, userInfo: pointer
        ) else {
            onTapUnavailable?()
            return
        }
        globalKeyTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)!
        globalKeySource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func remove() {
        if let localKeys { NSEvent.removeMonitor(localKeys) }
        if let globalKeyTap {
            CGEvent.tapEnable(tap: globalKeyTap, enable: false)
            CFMachPortInvalidate(globalKeyTap)
        }
        if let globalKeySource { CFRunLoopRemoveSource(CFRunLoopGetMain(), globalKeySource, .commonModes) }
        localKeys = nil
        globalKeyTap = nil
        globalKeySource = nil
    }

    deinit {
        remove()
    }
}

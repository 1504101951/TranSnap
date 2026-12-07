import AppKit

@MainActor
final class AppearanceObserver {
    private var observer: NSObjectProtocol?

    init(onChange: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(
            forName: AppConstants.appearanceChangedNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { onChange() }
        }
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

@MainActor
enum FloatingOverlayPanel {
    static func makePanel(
        frame: NSRect,
        level: NSWindow.Level = .floating,
        ignoresMouseEvents: Bool = true,
        identifier: NSUserInterfaceItemIdentifier? = nil,
        collectionBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    ) -> NSPanel {
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        configure(
            panel,
            level: level,
            ignoresMouseEvents: ignoresMouseEvents,
            identifier: identifier,
            collectionBehavior: collectionBehavior
        )
        return panel
    }

    static func makeWindow(
        frame: NSRect,
        level: NSWindow.Level = .floating,
        ignoresMouseEvents: Bool = true,
        identifier: NSUserInterfaceItemIdentifier? = nil,
        collectionBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    ) -> NSWindow {
        let window = NSWindow(
            contentRect: frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        configure(
            window,
            level: level,
            ignoresMouseEvents: ignoresMouseEvents,
            identifier: identifier,
            collectionBehavior: collectionBehavior
        )
        return window
    }

    private static func configure(
        _ window: NSWindow,
        level: NSWindow.Level,
        ignoresMouseEvents: Bool,
        identifier: NSUserInterfaceItemIdentifier?,
        collectionBehavior: NSWindow.CollectionBehavior
    ) {
        if let identifier { window.identifier = identifier }
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        OverlayWindowStyle.apply(
            window,
            level: level,
            collectionBehavior: collectionBehavior,
            ignoresMouseEvents: ignoresMouseEvents
        )
        NativeGlassFactory.applyAppearance(to: window)
    }
}

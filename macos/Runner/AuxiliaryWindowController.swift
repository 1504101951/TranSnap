import Cocoa
import FlutterMacOS

final class AuxiliaryWindowController: NSObject, NSWindowDelegate {
    private let host = EngineWindowHost()
    private var window: NSWindow?
    private let engineName: String
    private let entrypoint: String
    private var title: String
    private let size: NSSize
    private let minSize: NSSize?
    private let autosaveName: NSWindow.FrameAutosaveName?
    private let refreshMethod: String?
    private let refreshesOnFocus: Bool
    private let fullSizeTitlebar: Bool
    private let compactToolbar: Bool
    private let usesWindowGlass: Bool
    private let startFailureName: String
    private var idleTimer: Timer?
    private var pendingCall: (method: String, arguments: Any?)?
    private var settingsWindowState: [String: Any]?
    let shortcutRecorder: ShortcutRecorder?
    private let onClose: (() -> Void)?
    var routeRequest: ((FlutterMethodCall, @escaping FlutterResult) -> Void)?

    var isKeyWindow: Bool { window?.isKeyWindow == true }

    init(engineName: String, entrypoint: String, title: String, size: NSSize,
         minSize: NSSize? = nil, autosaveName: NSWindow.FrameAutosaveName? = nil,
         refreshMethod: String? = nil, refreshesOnFocus: Bool = false,
         fullSizeTitlebar: Bool = false, compactToolbar: Bool = false,
         usesWindowGlass: Bool = false,
         startFailureName: String? = nil,
         shortcutRecorder: ShortcutRecorder? = nil, onClose: (() -> Void)? = nil) {
        self.engineName = engineName
        self.entrypoint = entrypoint
        self.title = title
        self.size = size
        self.minSize = minSize
        self.autosaveName = autosaveName
        self.refreshMethod = refreshMethod
        self.refreshesOnFocus = refreshesOnFocus
        self.fullSizeTitlebar = fullSizeTitlebar
        self.compactToolbar = compactToolbar
        self.usesWindowGlass = usesWindowGlass
        self.startFailureName = startFailureName ?? "\(title)窗口"
        self.shortcutRecorder = shortcutRecorder
        self.onClose = onClose
        super.init()
    }

    func show(then method: String? = nil, arguments: Any? = nil) {
        idleTimer?.invalidate()
        idleTimer = nil
        if let window {
            fitSettingsWindow(window)
            refresh()
            if let method { invoke(method, arguments: arguments) }
            WindowEngine.present(window)
            return
        }
        if let method { pendingCall = (method, arguments) }
        guard !host.isStarting else { return }
        host.start(
            name: engineName, entrypoint: entrypoint, channelName: AppConstants.settingsChannel,
            handler: { [weak self] call, result in
                if call.method == AppConstants.settingsWindowStateMethod {
                    result(self?.settingsWindowState)
                    return
                }
                if call.method == AppConstants.setWindowTitleMethod {
                    guard let title = call.argumentsDictionary["title"] as? String else {
                        result(FlutterMethodCall.badArgs("缺少窗口标题"))
                        return
                    }
                    self?.window?.title = title
                    result(nil)
                    return
                }
                if call.method == AppConstants.startWindowDragMethod {
                    WindowEngine.beginDrag(self?.window)
                    result(nil)
                    return
                }
                if call.method == AppConstants.recordShortcutMethod, let recorder = self?.shortcutRecorder {
                    recorder.record(isWindowKey: { self?.window?.isKeyWindow == true }, result: result)
                    return
                }
                if call.method == AppConstants.zoomWindowMethod {
                    self?.window?.performZoom(nil)
                    result(nil)
                    return
                }
                if let routeRequest = self?.routeRequest {
                    routeRequest(call, result)
                    return
                }
                result(FlutterMethodNotImplemented)
            }, completion: { [weak self] started in
                guard let self else { return }
                defer { self.pendingCall = nil }
                guard let started else {
                    WindowEngine.reportStartFailure(self.startFailureName)
                    return
                }
                let window = WindowEngine.makeWindow(
                    flutter: started.flutter, title: self.title, size: self.size,
                    minSize: self.minSize, delegate: self, autosaveName: self.autosaveName,
                    fullSizeTitlebar: self.fullSizeTitlebar, compactToolbar: self.compactToolbar,
                    usesWindowGlass: self.usesWindowGlass)
                self.window = window
                self.fitSettingsWindow(window)
                if let call = self.pendingCall { self.invoke(call.method, arguments: call.arguments) }
                WindowEngine.present(window)
            })
    }

    func refresh() {
        guard let refreshMethod else { return }
        host.invoke(refreshMethod, arguments: nil)
    }

    func invoke(_ method: String, arguments: Any? = nil) {
        host.invoke(method, arguments: arguments)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if let window { fitSettingsWindow(window) }
    }

    private func fitSettingsWindow(_ window: NSWindow) {
        guard entrypoint == AppConstants.settingsEntrypoint,
              let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let minimum = NSSize(width: min(size.width, visible.width), height: min(size.height, visible.height))
        window.minSize = minimum
        let old = window.frame
        let width = min(visible.width, max(minimum.width, old.width))
        let height = min(visible.height, max(minimum.height, old.height))
        let frame = NSRect(x: min(max(visible.minX, old.minX), visible.maxX - width),
                           y: min(max(visible.minY, old.maxY - height), visible.maxY - height),
                           width: width, height: height)
        if frame != old { window.setFrame(frame, display: true) }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard refreshesOnFocus else { return }
        refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        shortcutRecorder?.finish(nil)
    }

    func close() {
        pendingCall = nil
        host.cancelPending()
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let window { DockPresence.leave(window) }
        onClose?()
        guard entrypoint == AppConstants.settingsEntrypoint else {
            host.release()
            window = nil
            return
        }
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(
            timeInterval: AppConstants.settingsEngineIdleReleaseDelay,
            target: self, selector: #selector(releaseIdleSettings), userInfo: nil, repeats: false)
    }

    @objc private func releaseIdleSettings(_ timer: Timer) {
        guard idleTimer === timer, let window, !window.isVisible, window.attachedSheet == nil else { return }
        host.channel?.invokeMethod(AppConstants.settingsWindowStateMethod, arguments: nil) { [weak self, weak window] reply in
            guard let self, let window, self.idleTimer === timer, self.window === window,
                  !window.isVisible, window.attachedSheet == nil else { return }
            self.idleTimer = nil
            guard let state = reply as? [String: Any] else { return }
            self.settingsWindowState = state
            self.title = window.title
            window.delegate = nil
            self.host.release()
            window.contentViewController = nil
            self.window = nil
        }
    }

    func shutdown() {
        idleTimer?.invalidate()
        idleTimer = nil
        pendingCall = nil
        host.cancelPending()
        shortcutRecorder?.finish(nil)
        if let window { DockPresence.leave(window) }
        onClose?()
        window?.delegate = nil
        window?.close()
        window = nil
        host.release()
    }

    deinit { shutdown() }
}

extension AuxiliaryWindowController {
    static func settings() -> AuxiliaryWindowController {
        let size = NSSize(width: 760, height: 640)
        return AuxiliaryWindowController(
            engineName: AppConstants.settingsEngineName,
            entrypoint: AppConstants.settingsEntrypoint,
            title: "权限",
            size: size,
            minSize: size,
            autosaveName: AppConstants.settingsWindowAutosaveName,
            refreshMethod: AppConstants.refreshSettingsMethod,
            fullSizeTitlebar: true,
            usesWindowGlass: true,
            startFailureName: "设置窗口",
            shortcutRecorder: ShortcutRecorder()
        )
    }
}

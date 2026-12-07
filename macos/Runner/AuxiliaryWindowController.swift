import Cocoa
import FlutterMacOS

final class AuxiliaryWindowController: NSObject, NSWindowDelegate {
    private let host = EngineWindowHost()
    private var window: NSWindow?
    private let engineName: String
    private let entrypoint: String
    private let title: String
    private let size: NSSize
    private let minSize: NSSize?
    private let autosaveName: NSWindow.FrameAutosaveName?
    private let refreshMethod: String?
    private let refreshesOnFocus: Bool
    private let fullSizeTitlebar: Bool
    private let compactToolbar: Bool
    private let startFailureName: String
    private let retainsEngineOnClose: Bool
    let shortcutRecorder: ShortcutRecorder?
    private let onClose: (() -> Void)?
    var routeRequest: ((FlutterMethodCall, @escaping FlutterResult) -> Void)?

    var isKeyWindow: Bool { window?.isKeyWindow == true }

    init(engineName: String, entrypoint: String, title: String, size: NSSize,
         minSize: NSSize? = nil, autosaveName: NSWindow.FrameAutosaveName? = nil,
         refreshMethod: String? = nil, refreshesOnFocus: Bool = false,
         fullSizeTitlebar: Bool = false, compactToolbar: Bool = false,
         startFailureName: String? = nil, retainsEngineOnClose: Bool = false,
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
        self.startFailureName = startFailureName ?? "\(title)窗口"
        self.retainsEngineOnClose = retainsEngineOnClose
        self.shortcutRecorder = shortcutRecorder
        self.onClose = onClose
        super.init()
    }

    func show() {
        if let window {
            refresh()
            WindowEngine.present(window)
            return
        }
        guard !host.isStarting else { return }
        host.start(
            name: engineName, entrypoint: entrypoint, channelName: AppConstants.settingsChannel,
            handler: { [weak self] call, result in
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
                guard let started else {
                    WindowEngine.reportStartFailure(self.startFailureName)
                    return
                }
                let window = WindowEngine.makeWindow(
                    flutter: started.flutter, title: self.title, size: self.size,
                    minSize: self.minSize, delegate: self, autosaveName: self.autosaveName,
                    fullSizeTitlebar: self.fullSizeTitlebar, compactToolbar: self.compactToolbar)
                self.window = window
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

    func windowDidBecomeKey(_ notification: Notification) {
        guard refreshesOnFocus else { return }
        refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        shortcutRecorder?.finish(nil)
    }

    func close() {
        host.cancelPending()
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let window { DockPresence.leave(window) }
        onClose?()
        guard !retainsEngineOnClose else { return }
        host.release()
        window = nil
    }

    func shutdown() {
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
        AuxiliaryWindowController(
            engineName: AppConstants.settingsEngineName,
            entrypoint: AppConstants.settingsEntrypoint,
            title: "权限与启动",
            size: NSSize(width: 760, height: 640),
            minSize: NSSize(width: 680, height: 480),
            autosaveName: AppConstants.settingsWindowAutosaveName,
            refreshMethod: AppConstants.refreshSettingsMethod,
            fullSizeTitlebar: true,
            startFailureName: "设置窗口",
            retainsEngineOnClose: true,
            shortcutRecorder: ShortcutRecorder()
        )
    }
}

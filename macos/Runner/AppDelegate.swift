import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
    static func main() {
        if CommandLine.arguments.dropFirst().elementsEqual(["--prepare-ocr"]) {
            let start = ContinuousClock.now
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                PerformanceLog.record("ocr-prewarm-timeout", since: start)
                exit(EXIT_FAILURE)
            }
            Task.detached(priority: .utility) {
                let ready = await ScreenCaptureService.prewarmTextRecognition()
                exit(ready ? EXIT_SUCCESS : EXIT_FAILURE)
            }
            dispatchMain()
        }
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }

    private let settingsWindow = AuxiliaryWindowController.settings()
    private var tutorial: TutorialCoordinator?
    private let permissionWizard = AuxiliaryWindowController(
        engineName: AppConstants.permissionWizardEngineName,
        entrypoint: AppConstants.permissionWizardEntrypoint,
        title: "授权",
        size: NSSize(width: 480, height: 360),
        minSize: AppConstants.permissionWizardMinSize,
        refreshMethod: AppConstants.permissionStatusChangedMethod,
        refreshesOnFocus: true
    )
    private let historyWindow = AuxiliaryWindowController(
        engineName: AppConstants.historyEngineName,
        entrypoint: AppConstants.historyEntrypoint,
        title: "历史记录",
        size: NSSize(width: 520, height: 640),
        minSize: AppConstants.historyWindowMinSize,
        autosaveName: AppConstants.historyWindowAutosaveName,
        refreshMethod: AppConstants.historyChangedMethod,
        fullSizeTitlebar: true,
        compactToolbar: true,
        usesWindowGlass: true
    )
    private var launchedAtLogin = false
    private var historyObserver: NSObjectProtocol?

    override func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == kAEOpenApplication &&
            event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
    private var flutterViewController: FlutterViewController?
    private var bridge: MacPlatformBridge?
    private let overlay = OverlayPanelController()
    private let selectionMonitor = SelectionMonitor()

    override func applicationDidFinishLaunching(_ notification: Notification) {
        let launchStart = ContinuousClock.now
        defer { PerformanceLog.record("launch-finish", since: launchStart) }
        if !AppPreferences.isTestHost {
            Task.detached(priority: .utility) { await ScreenCaptureService.prewarmTextRecognition() }
        }
        AppPreferences.normalizeShortcuts()
        let flutter = FlutterViewController()
        flutterViewController = flutter
        _ = flutter.view
        _ = flutter.engine.run(withEntrypoint: nil)
        PerformanceLog.record("launch-engine-run", since: launchStart)
        RegisterGeneratedPlugins(registry: flutter)
        NativeGlassFactory.register(with: flutter)
        overlay.attachFlutter(flutter)
        let bridge = MacPlatformBridge.register(
            with: flutter.engine.binaryMessenger,
            overlay: overlay,
            selectionMonitor: selectionMonitor
        )
        self.bridge = bridge
        StatusBarController.shared.bridge = bridge
        for controller in [settingsWindow, permissionWizard, historyWindow] {
            controller.routeRequest = bridge.routeWindowRequest
            controller.shortcutRecorder?.setHotKeyInterceptor = { [weak bridge] handler in
                bridge?.shortcutRecorder = handler
            }
        }

        hideMainWindowOnly()
        StatusBarController.shared.showSettings = { [weak self] in self?.settingsWindow.show() }
        StatusBarController.shared.refreshSettings = { [weak self] in self?.settingsWindow.refresh() }
        StatusBarController.shared.showHistory = { [weak self] in self?.historyWindow.show() }
        StatusBarController.shared.install()
        bridge.showSpeechPermissions = { [weak self] in self?.permissionWizard.show() }
        bridge.showSpeechSettings = { [weak self] in self?.settingsWindow.show(then: AppConstants.showSpeechSettingsMethod) }
        bridge.showRecordings = { [weak self] in
            self?.historyWindow.show(then: AppConstants.showRecordingsMethod)
        }
        bridge.recordingsChanged = { [weak self] value in
            self?.historyWindow.invoke(AppConstants.recordingsChangedMethod, arguments: value)
            self?.settingsWindow.invoke(AppConstants.recordingsChangedMethod, arguments: value)
        }
        bridge.speechStateChanged = { [weak self] value in
            self?.settingsWindow.invoke(AppConstants.publishSpeechStateMethod, arguments: value)
        }
        bridge.closePermissionWizard = { [weak self] in self?.permissionWizard.close() }
        tutorial = TutorialCoordinator.install(
            bridge: bridge,
            selectionMonitor: selectionMonitor
        )
        historyObserver = NotificationCenter.default.addObserver(
            forName: AppConstants.historyChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.historyWindow.refresh() }
        bridge.onReady = { [weak self, weak bridge] in
            guard !AppPreferences.isTestHost else { return }
            bridge?.screenshot.prewarm()
            let access = AccessibilitySelection.isTrusted(prompt: false)
            let screen = ScreenCaptureService.isAuthorized()
            if access && screen {
                AppPreferences.store.set(true, forKey: AppConstants.permissionWizardFinishedKey)
                if self?.tutorial?.presentIfNeeded(accessibility: access, screenAccess: screen) == true {
                    return
                }
                if self?.launchedAtLogin == false { self?.settingsWindow.show() }
                return
            }
            self?.permissionWizard.show()
        }
        selectionMonitor.start()
        Task.detached(priority: .utility) {
            RecordingFiles.clearClipboardDirectory()
        }
        bridge.mcp.start(path: MCPSocket.defaultURL.path)
    }

    @IBAction func showAbout(_ sender: Any?) {
        settingsWindow.show(then: AppConstants.showAboutMethod)
    }

    @IBAction func showSettings(_ sender: Any?) {
        settingsWindow.show()
    }

    @IBAction func showHistory(_ sender: Any?) {
        historyWindow.show()
    }

    @IBAction func checkForUpdates(_ sender: Any?) {
        StatusBarController.shared.checkForUpdates()
    }

    @IBAction func showTutorial(_ sender: Any?) {
        tutorial?.openTutorial()
    }

    override func applicationDidBecomeActive(_ notification: Notification) {
        permissionWizard.refresh()
    }

    override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let capture = bridge?.capture else { return .terminateNow }
        if capture.hasPendingCapture {
            let response = AlertPresenter.present(
                title: "退出并丢弃当前采集？", info: "未保存的录制或长图将被删除。已经保存的文件会保留。",
                buttons: ["返回采集", "退出并丢弃"])
            guard response == .alertSecondButtonReturn else {
                capture.present(force: true)
                return .terminateCancel
            }
        }
        Task { @MainActor in
            if let voice = self.bridge?.voice, voice.isRecording || voice.windows.captionOpen {
                guard await voice.confirmExit() else {
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            self.settingsWindow.shutdown()
            self.tutorial?.shutdown()
            self.permissionWizard.close()
            self.historyWindow.close()
            await capture.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    override func applicationWillTerminate(_ notification: Notification) {
        bridge?.mcp.stop()
        bridge?.screenshot.shutdown()
    }

    override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    private func hideMainWindowOnly() {
        for window in NSApp.windows where window is MainFlutterWindow {
            window.orderOut(nil)
        }
    }
}

import Cocoa
import FlutterMacOS

enum TutorialConstants {
    static let engineName = "tutorial"
    static let entrypoint = "tutorialMain"
    static let finishedKey = "tutorialFinished"
    static let defaultSize = NSSize(width: 760, height: 640)
    static let minSize = NSSize(width: 680, height: 560)
    static let finishMethod = "finishTutorial"
    static let closeMethod = "closeTutorial"
    static let openMethod = "openTutorial"
    static let setStepMethod = "setTutorialStep"
    static let eventMethod = "tutorialEvent"
    static let showSelectionCardMethod = "tutorialShowSelectionCard"
}

enum TutorialRouting {
    static func shouldShowTutorial(accessibility: Bool, screenAccess: Bool, finished: Bool) -> Bool {
        accessibility && screenAccess && !finished
    }

    static func highlightActions(for step: String?) -> [String] {
        switch step {
        case "ocr":
            [AppConstants.screenshotOcrCopyAction, AppConstants.screenshotOcrTranslateAction]
        case "recording":
            [AppConstants.screenshotRecordAction, AppConstants.screenshotLiveAction]
        default:
            []
        }
    }
}

@MainActor
final class TutorialCoordinator: NSObject {
    private let bridge: MacPlatformBridge
    private var currentStep: String?
    private var window: AuxiliaryWindowController?

    private init(bridge: MacPlatformBridge) {
        self.bridge = bridge
        super.init()
        let recorder = ShortcutRecorder()
        recorder.setHotKeyInterceptor = { [weak bridge] handler in
            bridge?.shortcutRecorder = handler
        }
        let window = AuxiliaryWindowController(
            engineName: TutorialConstants.engineName,
            entrypoint: TutorialConstants.entrypoint,
            title: "使用教程",
            size: TutorialConstants.defaultSize,
            minSize: TutorialConstants.minSize,
            refreshMethod: AppConstants.refreshSettingsMethod,
            fullSizeTitlebar: true,
            startFailureName: "使用教程窗口",
            retainsEngineOnClose: false,
            shortcutRecorder: recorder,
            onClose: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.clearStep()
                }
            }
        )
        window.routeRequest = { [weak bridge] call, result in
            bridge?.routeWindowRequest(call, result: result)
        }
        self.window = window
    }

    static func install(
        bridge: MacPlatformBridge,
        selectionMonitor: SelectionMonitor
    ) -> TutorialCoordinator {
        let coordinator = TutorialCoordinator(bridge: bridge)
        selectionMonitor.interceptHotKey = { [weak coordinator] hotKey in
            coordinator?.handleHotKey(hotKey) == true
        }
        bridge.screenshot.onActionCompleted = { [weak coordinator] action in
            Task { @MainActor [weak coordinator] in
                coordinator?.handleActionCompleted(action)
            }
        }
        bridge.requestInterceptor = { [weak coordinator, weak bridge] call, result in
            switch call.method {
            case TutorialConstants.finishMethod:
                AppPreferences.store.set(true, forKey: TutorialConstants.finishedKey)
                Task { @MainActor [weak coordinator] in coordinator?.clearStep() }
                result(nil)
                return true
            case TutorialConstants.closeMethod:
                Task { @MainActor [weak coordinator] in
                    coordinator?.clearStep()
                    coordinator?.window?.close()
                }
                result(nil)
                return true
            case TutorialConstants.openMethod:
                Task { @MainActor [weak coordinator] in
                    coordinator?.openTutorial()
                }
                result(nil)
                return true
            case TutorialConstants.setStepMethod:
                let step = (call.arguments as? [String: Any])?["step"] as? String
                Task { @MainActor [weak coordinator] in coordinator?.setStep(step) }
                result(nil)
                return true
            case TutorialConstants.showSelectionCardMethod:
                let args = call.arguments as? [String: Any] ?? [:]
                guard let text = args["text"] as? String,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    result(FlutterError(
                        code: AppConstants.badArgsError,
                        message: "tutorialShowSelectionCard 需要 text",
                        details: nil
                    ))
                    return true
                }
                let anchor = NSEvent.mouseLocation
                bridge?.emitSelectionCaptured(
                    text: text,
                    gesture: SelectionGesture.hotkey.rawValue,
                    readFailure: nil,
                    x: anchor.x,
                    y: anchor.y,
                    sourcePID: getpid(),
                    sourceAppName: "TranSnap"
                )
                result(nil)
                return true
            default:
                return false
            }
        }
        return coordinator
    }

    func presentIfNeeded(accessibility: Bool, screenAccess: Bool) -> Bool {
        let finished = AppPreferences.store.bool(forKey: TutorialConstants.finishedKey)
        guard TutorialRouting.shouldShowTutorial(
            accessibility: accessibility,
            screenAccess: screenAccess,
            finished: finished
        ) else {
            return false
        }
        window?.show()
        return true
    }

    func shutdown() {
        clearStep()
        window?.shutdown()
    }

    @objc private func openTutorial() {
        window?.show()
    }

    private func setStep(_ step: String?) {
        currentStep = step
        bridge.screenshot.setHighlightedActions(TutorialRouting.highlightActions(for: step))
    }

    private func clearStep() {
        currentStep = nil
        bridge.screenshot.setHighlightedActions([])
    }

    private func handleHotKey(_ hotKey: GlobalHotKey) -> Bool {
        guard window?.isKeyWindow == true else { return false }
        if hotKey == .input && currentStep == "input" {
            window?.invoke(TutorialConstants.eventMethod, arguments: ["type": "inputHotkey"])
            return true
        }
        if hotKey == .translate && currentStep == "selection" {
            window?.invoke(TutorialConstants.eventMethod, arguments: ["type": "selectionHotkey"])
            return true
        }
        return false
    }

    private func handleActionCompleted(_ action: String) {
        if currentStep == "ocr" && action == AppConstants.screenshotOcrCopyAction {
            window?.invoke(TutorialConstants.eventMethod, arguments: ["type": "ocrCompleted"])
        } else if currentStep == "ocr" && action == AppConstants.screenshotOcrTranslateAction {
            window?.invoke(TutorialConstants.eventMethod, arguments: ["type": "ocrTranslateCompleted"])
        } else if currentStep == "recording" && action == AppConstants.screenshotLiveAction {
            window?.invoke(TutorialConstants.eventMethod, arguments: ["type": "liveStarted"])
        }
    }
}

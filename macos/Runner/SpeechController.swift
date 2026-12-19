import AppKit
import AVFoundation
import FlutterMacOS

@MainActor
final class SpeechController {
    private weak var bridge: MacPlatformBridge?
    private let capture = SpeechCapture()
    let windows: SpeechWindows
    var requestedPermissions: [SoundSource] = []
    private var opening: Task<Void, Never>?
    private var captionID: String?
    private var recordingID: String?
    private var captionPaused = false
    private var started: TimeInterval?
    private var elapsed: TimeInterval = 0
    var isRecording: Bool { recordingID != nil }
    var paused: Bool { isRecording && started == nil }

    nonisolated static var canRecordMicrophone: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    var duration: String {
        let seconds = Int(elapsed + (started.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    init(bridge: MacPlatformBridge) {
        self.bridge = bridge
        windows = SpeechWindows(bridge: bridge)
        capture.samples = { [weak self] id, source, data in
            DispatchQueue.main.async {
                self?.emit(id, .samples, ["source": source.rawValue, "pcm": FlutterStandardTypedData(bytes: data)])
            }
        }
        capture.failed = { [weak self] id, message in
            DispatchQueue.main.async {
                self?.emit(id, .error, ["error": message])
            }
        }
    }

    func command(_ action: SpeechAction, source: String? = nil) {
        var args = ["action": action.rawValue]
        args["source"] = source
        bridge?.requestApplication(AppConstants.speechCommandMethod, arguments: args) { [weak self] result in
            if let error = result as? FlutterError {
                if self?.requestedPermissions.isEmpty == true {
                    AlertPresenter.present(title: "语音操作失败", info: error.message ?? "")
                }
            } else if action == .source {
                StatusBarController.shared.refreshSettings?()
            }
        }
    }

    func confirmExit() async -> Bool {
        let value = await bridge?.requestApplication(AppConstants.speechCommandMethod, arguments: ["action": SpeechAction.exit.rawValue])
        if let failure = value as? FlutterError {
            AlertPresenter.present(title: "无法保存录音", info: failure.message ?? "")
        }
        return value as? Bool == true
    }

    private func emit(_ id: String, _ event: SpeechEvent, _ values: [String: Any]) {
        guard id == captionID || id == recordingID else { return }
        var args = values
        args["id"] = id
        args["event"] = event.rawValue
        bridge?.requestApplication(AppConstants.speechEventMethod, arguments: args) { _ in }
    }

    private func begin(_ args: [String: Any]) async throws -> Int {
        guard let id = args["id"] as? String, let sourceNames = args["sources"] as? [String],
              let role = (args["use"] as? String).flatMap(SpeechUse.init(rawValue:)),
              let engine = (args["engine"] as? String).flatMap(SpeechEngine.init(rawValue:)),
              let language = args["language"] as? String, let recognize = args["recognize"] as? Bool else {
            throw SpeechProblem("语音参数不完整。")
        }
        let sources = sourceNames.compactMap(SoundSource.init(rawValue:))
        guard !sources.isEmpty, sources.count == sourceNames.count else { throw SpeechProblem("无效的声音来源。") }
        let denied = sources.filter { source in
            source == .microphone ? !Self.canRecordMicrophone : !ScreenCaptureService.isAuthorized()
        }
        if !denied.isEmpty {
            requestedPermissions = sources
            bridge?.showSpeechPermissions?()
            throw SpeechProblem("请完成录音权限授权后重试。")
        }
        requestedPermissions.removeAll()
        if role == .meeting {
            guard let path = args["path"] as? String else { throw SpeechProblem("录音路径缺失。") }
            try await capture.start(id: id, sources: sources, url: URL(fileURLWithPath: path), recognize: recognize, caption: nil)
            recordingID = id
            started = ProcessInfo.processInfo.systemUptime
            elapsed = 0
            StatusBarController.shared.updateRecording()
        } else {
            captionID = id
            captionPaused = false
            opening = Task { [weak self] in
                guard let self else { return }
                var recognition: SystemRecognition?
                do {
                    if engine == .system {
                        let system = try await SystemRecognition(language: language, progressive: true) { [weak self] status, progress in
                            Task { @MainActor in
                                var event: [String: Any] = [:]
                                event["status"] = status
                                event["progress"] = progress
                                self?.emit(id, .status, event)
                            }
                        }
                        recognition = system
                        try await system.start { [weak self] text, final in
                            Task { @MainActor in
                                self?.emit(id, .text, ["text": text, "final": final])
                            }
                        } failure: { [weak self] message in
                            Task { @MainActor in self?.emit(id, .error, ["error": message]) }
                        }
                    }
                    try Task.checkCancellation()
                    try await capture.start(id: id, sources: sources, url: nil, recognize: true, caption: recognition)
                    if captionPaused { try capture.setPaused(id: id, value: true) }
                } catch {
                    await recognition?.cancel()
                    if !Task.isCancelled { emit(id, .error, ["error": error.localizedDescription]) }
                }
            }
        }
        return Int(Date().timeIntervalSince1970 * 1000)
    }

    private func end(_ id: String, discard: Bool) async throws -> Int {
        if id == captionID {
            opening?.cancel()
            opening = nil
            captionID = nil
        }
        defer {
            if recordingID == id {
                recordingID = nil
                started = nil
                StatusBarController.shared.updateRecording()
            }
        }
        return try await capture.stop(id: id, discard: discard)
    }

    private func pause(_ id: String, value: Bool) throws {
        if id == captionID { captionPaused = value }
        try capture.setPaused(id: id, value: value)
        guard id == recordingID, value != paused else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let started { elapsed += now - started }
        started = value ? nil : now
        StatusBarController.shared.updateRecording()
    }

    private func prompt(_ args: [String: Any]) -> [String: Bool] {
        let type = args["prompt"] as? String
        let alert = NSAlert()
        alert.messageText = args["message"] as? String ?? ""
        let button = switch type {
        case "consent", "audio": "开始录音"
        case "discard": "放弃录音"
        case "exit": "保存并退出"
        default: "好"
        }
        if type == "consent" {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "不再提示"
        }
        alert.addButton(withTitle: button)
        if type != "error" { alert.addButton(withTitle: "取消") }
        NSApp.activate()
        let accepted = alert.runModal() == .alertFirstButtonReturn
        return ["accepted": accepted, "skip": alert.suppressionButton?.state == .on]
    }

    func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) async {
        let args = call.argumentsDictionary
        do {
            switch call.method {
            case AppConstants.speechCatalogMethod:
                result(await SystemRecognition.catalog())
            case AppConstants.requestMicrophoneAccessMethod:
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                if !granted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
                result(granted)
            case AppConstants.beginSpeechMethod:
                result(try await begin(args))
            case AppConstants.pauseSpeechMethod:
                guard let id = args["id"] as? String, let paused = args["paused"] as? Bool else {
                    throw SpeechProblem("无效的暂停状态。")
                }
                try pause(id, value: paused)
                result(nil)
            case AppConstants.endSpeechMethod:
                guard let id = args["id"] as? String else { throw SpeechProblem("语音会话不存在。") }
                result(try await end(id, discard: args["discard"] as? Bool == true))
            case AppConstants.transcribeAudioMethod:
                guard let pcm = args["pcm"] as? FlutterStandardTypedData, let language = args["language"] as? String else {
                    throw SpeechProblem("缺少声音数据或识别语言。")
                }
                result(try await SystemRecognition.transcribe(pcm.data, language: language))
            case AppConstants.readSpeechAudioMethod, AppConstants.identifySpeakersMethod:
                guard let path = args["path"] as? String, let channel = args["channel"] as? Int else {
                    throw SpeechProblem("缺少录音路径或声道。")
                }
                let url = URL(fileURLWithPath: path)
                if call.method == AppConstants.identifySpeakersMethod, let models = args["models"] as? String {
                    result(try await MeetingSpeakers.identify(url: url, channel: channel, directory: URL(fileURLWithPath: models)))
                } else if let start = args["start"] as? Int, let end = args["end"] as? Int {
                    let pcm = try await Task.detached { try VoicePCM.read(url, channel: channel, start: start, end: end) }.value
                    result(FlutterStandardTypedData(bytes: pcm))
                } else {
                    throw SpeechProblem("缺少录音时间范围或声纹模型。")
                }
            case AppConstants.meetingPromptMethod:
                result(prompt(args))
            default:
                try windows.handle(call, result)
            }
        } catch {
            result(FlutterError(code: AppConstants.speechFailedError, message: error.localizedDescription, details: nil))
        }
    }
}

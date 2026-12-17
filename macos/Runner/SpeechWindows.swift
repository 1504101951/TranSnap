import AppKit
import AVFoundation
import FlutterMacOS
import UniformTypeIdentifiers

@MainActor
final class SpeechWindows: NSObject {
    private weak var bridge: MacPlatformBridge?
    private let host = EngineWindowHost()
    private var panel: NSPanel?
    private var screen: NSScreen?
    private var selection: [String: String]?
    private var latest: [String: Any] = [:]
    private var meetingID: String?
    private var audio: URL?
    private var player: AVAudioPlayer?
    private lazy var detail = AuxiliaryWindowController(
        engineName: AppConstants.meetingEntrypoint, entrypoint: AppConstants.meetingEntrypoint,
        title: "录音", size: AppConstants.documentSize, minSize: AppConstants.documentMinimumSize,
        refreshMethod: AppConstants.recordingsChangedMethod, onClose: { [weak self] in self?.resetPlayer() }
    )
    var captionOpen: Bool { panel != nil || host.isStarting }

    init(bridge: MacPlatformBridge) {
        self.bridge = bridge
    }

    private func resetPlayer() {
        player?.stop()
        player = nil
        audio = nil
        meetingID = nil
    }

    func refresh(_ id: String?) {
        if id == nil || id == meetingID { detail.refresh() }
    }

    private func showCaption(_ open: Bool) {
        if !open {
            panel?.orderOut(nil)
            panel?.contentViewController = nil
            panel = nil
            host.release()
            latest = [:]
            StatusBarController.shared.reloadMenu()
            return
        }
        guard !captionOpen else { return }
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        host.start(name: AppConstants.captionEntrypoint, entrypoint: AppConstants.captionEntrypoint,
                   channelName: AppConstants.settingsChannel, handler: { [weak self] call, result in
            self?.bridge?.routeWindowRequest(call, result: result)
        }) { [weak self] started in
            guard let self else { return }
            guard let started, let screen else {
                WindowEngine.reportStartFailure("实时字幕")
                bridge?.voice.command(.captions)
                return
            }
            let rect = Self.captionFrame(size: NSSize(width: screen.visibleFrame.width * 0.6, height: 64),
                                         area: screen.visibleFrame, position: savedPosition(screen))
            let panel = FloatingOverlayPanel.makePanel(frame: rect, level: .screenSaver, ignoresMouseEvents: false)
            panel.acceptsMouseMovedEvents = true
            panel.contentViewController = started.flutter
            self.panel = panel
            panel.orderFrontRegardless()
            host.invoke(AppConstants.positionCaptionMethod)
            if !latest.isEmpty { host.invoke(AppConstants.publishCaptionMethod, arguments: latest) }
            StatusBarController.shared.reloadMenu()
        }
    }

    static func captionFrame(size: NSSize, area: NSRect, position: NSPoint?, bottomInset: CGFloat = 0) -> NSRect {
        let width = min(size.width, area.width * 0.6)
        let height = min(size.height, area.height)
        let center = position?.x ?? area.midX
        let bottom = position?.y ?? area.minY + 80 - bottomInset
        return NSRect(x: min(max(area.minX, center - width / 2), area.maxX - width),
                      y: min(max(area.minY, bottom), area.maxY - height), width: width, height: height)
    }

    private func savedPosition(_ screen: NSScreen) -> NSPoint? {
        guard let id = screen.displayID, let all = AppPreferences.store.dictionary(forKey: AppConstants.captionPositionsKey),
              let point = all[String(id)] as? [Double], point.count == 2 else { return nil }
        return NSPoint(x: screen.visibleFrame.minX + point[0], y: screen.visibleFrame.minY + point[1])
    }

    private func position(_ args: [String: Any]) -> CGFloat? {
        guard let screen else { return nil }
        let visible = screen.visibleFrame
        if let panel, let width = args["width"] as? Double, let height = args["height"] as? Double, width > 0, height > 0 {
            let frame = Self.captionFrame(size: NSSize(width: width.rounded(.up), height: height.rounded(.up)),
                                          area: visible, position: savedPosition(screen), bottomInset: args["bottomInset"] as? CGFloat ?? 0)
            panel.setFrame(frame, display: true)
        }
        return visible.width * 0.6
    }

    private func drag() {
        guard let panel else { return }
        WindowEngine.beginDrag(panel)
        guard let display = panel.screen, let id = display.displayID else { return }
        screen = display
        let area = display.visibleFrame
        var positions = AppPreferences.store.dictionary(forKey: AppConstants.captionPositionsKey) ?? [:]
        positions[String(id)] = [panel.frame.midX - area.minX, panel.frame.minY - area.minY]
        AppPreferences.store.set(positions, forKey: AppConstants.captionPositionsKey)
        host.invoke(AppConstants.positionCaptionMethod)
    }

    @objc private func choose(_ sender: NSMenuItem) {
        selection = sender.representedObject as? [String: String]
    }

    private func menu(_ args: [String: Any]) -> [String: String]? {
        selection = nil
        let menu = NSMenu()
        for (key, name, group) in [("source", "声音来源", "sources"), ("language", "识别语言", "languages"), ("mode", "显示模式", "modes")] {
            let submenu = NSMenu()
            let values = args[group] as? [String: String] ?? [:]
            let keys = switch key {
            case "source": [SoundSource.system.rawValue, SoundSource.microphone.rawValue]
            case "mode": ["bilingual", "translated", "original"]
            default: values.keys.sorted { values[$0]!.localizedStandardCompare(values[$1]!) == .orderedAscending }
            }
            for value in keys {
                let entry = submenu.addItem(withTitle: values[value] ?? value, action: #selector(choose(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = [key: value]
                entry.state = value == args[key] as? String ? .on : .off
            }
            let item = menu.addItem(withTitle: name, action: nil, keyEquivalent: "")
            item.submenu = submenu
        }
        menu.addItem(.separator())
        let copy = menu.addItem(withTitle: "复制本次全部字幕", action: #selector(choose(_:)), keyEquivalent: "")
        copy.representedObject = ["copy": "true"]
        copy.target = self
        AppFonts.apply(to: menu)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return selection
    }

    private func playback(_ args: [String: Any]) throws -> [String: Any] {
        guard let audio, args["id"] as? String == meetingID else { throw SpeechProblem("录音已关闭。") }
        let player = try player ?? AVAudioPlayer(contentsOf: audio)
        self.player = player
        if let position = args["position"] as? Int { player.currentTime = Double(position) / 1000 }
        if let play = args["play"] as? Bool {
            if play {
                if player.currentTime >= player.duration { player.currentTime = 0 }
                guard player.play() else { throw SpeechProblem("无法播放录音。") }
            } else {
                player.pause()
            }
        }
        return ["playing": player.isPlaying, "position": Int(player.currentTime * 1000)]
    }

    private func export(_ args: [String: Any], _ result: @escaping FlutterResult) throws {
        guard let audio, let name = args["suggestedName"] as? String, args["id"] as? String == meetingID else {
            throw SpeechProblem("录音已关闭。")
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Audio]
        panel.nameFieldStringValue = name
        panel.begin { choice in
            guard choice == .OK, let destination = panel.url else { result(nil); return }
            Task {
                do {
                    try await Task.detached {
                        if destination.standardizedFileURL == audio.standardizedFileURL { return }
                        let data = try Data(contentsOf: audio, options: .mappedIfSafe)
                        try data.write(to: destination, options: .atomic)
                    }.value
                    result(destination.path)
                } catch {
                    result(FlutterError(code: AppConstants.saveFailedError, message: error.localizedDescription, details: nil))
                }
            }
        }
    }

    func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) throws {
        let args = call.argumentsDictionary
        switch call.method {
        case AppConstants.showCaptionMethod:
            showCaption(args["open"] as? Bool == true)
        case AppConstants.publishCaptionMethod:
            latest = args
            host.invoke(AppConstants.publishCaptionMethod, arguments: args)
        case AppConstants.positionCaptionMethod:
            result(position(args))
            return
        case AppConstants.captionMenuMethod:
            result(menu(args))
            return
        case AppConstants.startWindowDragMethod:
            drag()
        case AppConstants.showMeetingMethod:
            guard let id = args["id"] as? String, let path = args["path"] as? String else { throw SpeechProblem("无效的录音。") }
            if id != meetingID {
                detail.close()
                resetPlayer()
                meetingID = id
                audio = URL(fileURLWithPath: path)
                detail.routeRequest = bridge?.routeWindowRequest
            }
            detail.show()
        case AppConstants.closeMeetingMethod:
            if args["id"] == nil || args["id"] as? String == meetingID { detail.close() }
        case AppConstants.meetingInfoMethod:
            result(meetingID)
            return
        case AppConstants.meetingPlaybackMethod:
            result(try playback(args))
            return
        case AppConstants.exportMeetingAudioMethod:
            try export(args, result)
            return
        case AppConstants.openRecordingsMethod:
            NSWorkspace.shared.open(AppConstants.applicationSupportURL.appendingPathComponent("Recordings", isDirectory: true))
        default:
            result(FlutterMethodNotImplemented)
            return
        }
        result(nil)
    }
}

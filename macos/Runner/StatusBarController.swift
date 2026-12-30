import AppKit
import FlutterMacOS

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    static let shared = StatusBarController()
    weak var bridge: MacPlatformBridge?

    private var statusItem: NSStatusItem?
    private var recordingTimer: Timer?
    private var installed = false
    private var countdown: Int?
    private var liveAbort = false
    private var captureActive = false
    private var mcpCaptures = 0
    private var stopControl: (() -> Void)?
    private var abortLiveTranslation: (() -> Void)?
    var showSettings: (() -> Void)?
    var refreshSettings: (() -> Void)?
    var showHistory: (() -> Void)?

    func install() {
        if installed { return }
        installed = true

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.isVisible = true
        item.button?.imagePosition = .imageOnly
        item.button?.title = ""
        statusItem = item
        if let button = item.button {
            let drop = MenuDropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.registerForDraggedTypes([.fileURL, .png, .tiff, .string])
            let hint = MenuDropHint { [weak button] in button?.window }
            drop.hint = hint.over
            drop.receive = { [weak self] payload, anchor in self?.receive(payload, anchor) }
            button.addSubview(drop)
        }
        syncStatusButton()
        reloadMenu()
        DispatchQueue.main.async { [weak self] in
            self?.statusItem?.isVisible = true
        }
    }

    func reloadMenu() {
        statusItem?.menu = makeMenu()
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        fill(menu)
        return menu
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let groups = [
            runningItems(), translationItems(), liveAbort ? [] : imageItems(), speechItems(),
            applicationItems(), liveAbort ? [] : permissionItems(),
            [item("检查更新", #selector(checkForUpdates)), item("退出", #selector(quit), key: "q")],
        ]
        for group in groups where !group.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            group.forEach(menu.addItem)
        }
    }

    private func item(_ title: String, _ action: Selector, key: String = "", hotKey: GlobalHotKey? = nil,
                      symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) }
        if let shortcut = hotKey?.formattedShortcut(in: AppPreferences.current) {
            item.title += shortcut.titleSuffix
            item.keyEquivalent = shortcut.keyEquivalent
            item.keyEquivalentModifierMask = shortcut.modifiers
        }
        return item
    }

    private func runningItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if stopControl != nil {
            items.append(item("停止操控", #selector(stopComputerControl), symbol: AppConstants.controlSymbol))
        }
        if liveAbort {
            items.append(item("停止实时翻译", #selector(abortLive), symbol: "stop.circle.fill"))
        } else if bridge?.capture.canStop == true {
            items.append(item("停止采集", #selector(stopCapture)))
        }
        return items
    }

    private func translationItems() -> [NSMenuItem] {
        [item("翻译剪贴板文字", #selector(translateClipboard)), item("翻译文档…", #selector(translateDocument))]
    }

    private func imageItems() -> [NSMenuItem] {
        [item("打开图片", #selector(openImage)), item("从剪贴板打开图片", #selector(openClipboardImage))]
    }

    private func applicationItems() -> [NSMenuItem] {
        [item("历史记录", #selector(openHistory)), item("设置", #selector(openSettings), key: ",")]
    }

    private func permissionItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if !AccessibilitySelection.isTrusted(prompt: false) {
            items.append(item("授予辅助功能权限", #selector(requestAccess)))
        }
        if !ScreenCaptureService.isAuthorized() {
            items.append(item("授予屏幕录制权限", #selector(requestScreenCapture)))
        }
        return items
    }

    func setLiveAbort(_ active: Bool, abort: (() -> Void)? = nil) {
        liveAbort = active
        abortLiveTranslation = abort
        syncStatusButton()
        reloadMenu()
    }

    func beginMCPCapture() -> () -> Void {
        mcpCaptures += 1
        syncStatusButton()
        let started = ContinuousClock.now
        return { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(until: started + AppConstants.mcpCaptureIndicatorMinimum, clock: .continuous)
                guard let self else { return }
                self.mcpCaptures = max(0, self.mcpCaptures - 1)
                self.syncStatusButton()
            }
        }
    }

    func setControlActive(_ active: Bool, stop: (() -> Void)?) {
        stopControl = active ? stop : nil
        syncStatusButton()
        reloadMenu()
    }

    @objc private func stopComputerControl() {
        stopControl?()
    }

    private func syncStatusButton() {
        guard let button = statusItem?.button else { return }
        button.title = ""
        button.action = nil
        button.target = nil

        let symbolName: String
        let description: String
        if liveAbort {
            symbolName = "stop.circle"
            description = stopControl != nil
                ? "TranSnap，实时翻译与操控运行中"
                : "TranSnap，实时翻译运行中"
        } else if let countdown {
            symbolName = "\(countdown).circle"
            description = "TranSnap，录制倒计时 \(countdown) 秒"
        } else if stopControl != nil {
            symbolName = AppConstants.controlSymbol
            description = "TranSnap，模型操控中"
        } else if captureActive {
            symbolName = mcpCaptures > 0 ? AppConstants.mcpCaptureSymbol : "translate"
            description = "TranSnap，采集中"
        } else if mcpCaptures > 0 {
            symbolName = AppConstants.mcpCaptureSymbol
            description = "TranSnap，agent 截图中"
        } else {
            symbolName = "translate"
            description = "TranSnap"
        }

        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description)
            ?? NSImage(systemSymbolName: "globe", accessibilityDescription: description)
        image?.isTemplate = true
        button.image = image
        updateRecordingLabel()
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    private func speechItems() -> [NSMenuItem] {
        guard let voice = bridge?.voice else { return [] }
        func command(_ title: String, _ action: SpeechAction, hotKey: GlobalHotKey? = nil) -> NSMenuItem {
            let command = item(title, #selector(voiceCommand(_:)), hotKey: hotKey)
            command.representedObject = action
            return command
        }
        let captions = command("实时字幕", .captions, hotKey: .captions)
        captions.state = voice.windows.captionOpen ? .on : .off
        if voice.isRecording {
            return [
                captions,
                command("结束录音", .meeting, hotKey: .meeting),
                command(voice.paused ? "继续录音" : "暂停录音", .pauseMeeting),
                command("放弃录音", .discardMeeting),
            ]
        }
        let source = NSMenuItem(title: "录音来源", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let selected = AppPreferences.current[AppConstants.meetingSourceKey] as? String ?? "both"
        for (value, title) in [("both", "麦克风与系统声音"), (SoundSource.microphone.rawValue, "仅麦克风"),
                               (SoundSource.system.rawValue, "仅系统声音")] {
            let option = item(title, #selector(voiceCommand(_:)))
            option.representedObject = value
            option.state = selected == value ? .on : .off
            submenu.addItem(option)
        }
        source.submenu = submenu
        return [captions, command("开始录音", .meeting, hotKey: .meeting), source]
    }

    @objc private func voiceCommand(_ item: NSMenuItem) {
        if let action = item.representedObject as? SpeechAction {
            bridge?.voice.command(action)
        } else if let source = item.representedObject as? String {
            bridge?.voice.command(.source, source: source)
        }
    }

    func updateRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        if let voice = bridge?.voice, voice.isRecording, !voice.paused {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateRecordingLabel() }
            }
            recordingTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        updateRecordingLabel()
        reloadMenu()
    }

    private func updateRecordingLabel() {
        guard let button = statusItem?.button else { return }
        guard let voice = bridge?.voice, voice.isRecording else {
            button.title = ""
            button.imagePosition = .imageOnly
            statusItem?.length = NSStatusItem.squareLength
            return
        }
        let text = NSAttributedString(string: voice.duration, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ])
        let padding: CGFloat = 4
        let diameter: CGFloat = 8
        let size = NSSize(width: ceil(text.size().width) + diameter + 3 * padding, height: ceil(text.size().height))
        let purple = NativeGlassFactory.resolvedAccentNSColor(for: button.effectiveAppearance, mode: "purple")
        let badge = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            purple.setFill()
            NSBezierPath(ovalIn: NSRect(x: padding, y: (rect.height - diameter) / 2, width: diameter, height: diameter)).fill()
            text.draw(at: NSPoint(x: 2 * padding + diameter, y: 0))
            return true
        }
        button.imagePosition = .imageLeading
        statusItem?.length = NSStatusItem.variableLength
        let attachment = NSTextAttachment()
        attachment.image = badge
        button.attributedTitle = NSAttributedString(attachment: attachment)
    }

    @objc private func abortLive() {
        abortLiveTranslation?()
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

    func menuWillOpen(_ menu: NSMenu) { AppFonts.apply(to: menu) }

    @objc private func openSettings() { showSettings?() }

    @objc private func openHistory() { showHistory?() }

    @objc private func translateClipboard() {
        let location = NSEvent.mouseLocation
        DispatchQueue.main.async { [weak self] in
            guard let text = NSPasteboard.general.string(forType: .string),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                FrontPrompt.run {
                    AlertPresenter.present(style: .informational, title: "剪贴板中没有文字", info: "请先复制文字，再从菜单翻译。")
                }
                return
            }
            self?.bridge?.emitProvidedText(text, sourceAppName: "剪贴板", at: location)
        }
    }

    @objc private func translateDocument() {
        DispatchQueue.main.async { [weak self] in self?.bridge?.documents.choose() }
    }

    private func receive(_ item: MenuDrop, _ anchor: NSPoint) {
        guard let bridge else { return }
        switch item {
        case .text(let text):
            bridge.emitProvidedText(text, sourceAppName: "拖放", at: anchor)
        case .image(let url):
            bridge.screenshot.openDroppedImage { try Data(contentsOf: url) }
        case .imageData(let data):
            bridge.screenshot.openDroppedImage { data }
        case .document(let urls, let ignored):
            bridge.documents.open(urls, ignored: ignored)
        }
    }

    @objc private func openImage() {
        DispatchQueue.main.async { [weak self] in self?.bridge?.screenshot.openImage() }
    }

    @objc private func openClipboardImage() {
        DispatchQueue.main.async { [weak self] in self?.bridge?.screenshot.openClipboardImage() }
    }

    func showCountdown(_ remaining: Int?) {
        guard countdown != remaining else { return }
        countdown = remaining
        syncStatusButton()
    }

    func setCaptureActive(_ active: Bool) {
        captureActive = active
        syncStatusButton()
    }

    @objc private func stopCapture() {
        guard let capture = bridge?.capture, capture.canStop else { return }
        capture.stop()
    }

    @objc func checkForUpdates() {
        bridge?.requestApplication(AppConstants.checkForUpdatesMethod) { value in
            if let error = value as? FlutterError {
                AlertPresenter.present(title: "无法检查更新", info: error.message ?? error.code)
            }
        }
    }

    @objc private func requestAccess() {
        if AccessibilitySelection.isTrusted(prompt: false) {
            reloadMenu()
            return
        }
        _ = AccessibilitySelection.isTrusted(prompt: true)
        AccessibilitySelection.openSettings()
    }

    @objc private func requestScreenCapture() {
        if ScreenCaptureService.isAuthorized() {
            reloadMenu()
            return
        }
        Task { @MainActor [weak self] in
            _ = await ScreenCaptureService.requestAccess(promoteToRegularApp: true)
            if !ScreenCaptureService.isAuthorized() {
                ScreenCaptureService.openScreenRecordingSettings()
            }
            self?.reloadMenu()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

}

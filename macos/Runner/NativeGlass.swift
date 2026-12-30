import Cocoa
import FlutterMacOS

final class NativeGlassFactory: NSObject, FlutterPlatformViewFactory {
    private let channel: FlutterMethodChannel
    private weak var controller: FlutterViewController?
    private var appearanceObserver: NSObjectProtocol?
    private var accentObserver: NSObjectProtocol?
    private var accessibilityObserver: NSObjectProtocol?

    init(controller: FlutterViewController) {
        self.controller = controller
        channel = FlutterMethodChannel(name: AppConstants.appearanceChannel, binaryMessenger: controller.engine.binaryMessenger)
        super.init()
        channel.setMethodCallHandler { call, result in
            guard call.method == AppConstants.getAppearanceMethod else { result(FlutterMethodNotImplemented); return }
            result(Self.appearanceSnapshot())
        }
        appearanceObserver = NotificationCenter.default.addObserver(forName: AppConstants.appearanceChangedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.broadcastAppearance()
        }
        accentObserver = NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.broadcastAppearance()
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.broadcastAppearance() }
    }

    static var preview: [String: Any] = [:]

    static var fontState: [String: Any] = [:]

    private static var visualPreferences: [String: Any] {
        AppPreferences.current.merging(preview) { _, previewed in previewed }
    }

    private func broadcastAppearance() {
        if let window = controller?.view.window { Self.applyAppearance(to: window) }
        channel.invokeMethod(AppConstants.appearanceChangedMethod, arguments: Self.appearanceSnapshot())
    }

    static func accentPair(_ mode: String) -> (light: Int, dark: Int)? {
        if let swatch = AppConstants.accentSwatches[mode] { return swatch }
        guard mode.count == 7, mode.hasPrefix("#"), let rgb = Int(mode.dropFirst(), radix: 16) else { return nil }
        let lift = { (channel: Int) in channel + Int((Double(255 - channel) * AppConstants.accentCustomDarkLift).rounded()) }
        let dark = lift((rgb >> 16) & 0xFF) << 16 | lift((rgb >> 8) & 0xFF) << 8 | lift(rgb & 0xFF)
        return (0xFF00_0000 | rgb, 0xFF00_0000 | dark)
    }

    static func appearanceSnapshot() -> [String: Any] {
        let preferences = visualPreferences
        let pair = accentPair(preferences[AppConstants.accentColorKey] as? String ?? AppConstants.accentSystem)
        return [AppConstants.glassAppearanceKey: preferences[AppConstants.glassAppearanceKey] as? String ?? AppConstants.appearanceSystem,
                AppConstants.glassOpacityKey: preferences[AppConstants.glassOpacityKey]!,
                AppConstants.accentForegroundKey: preferences[AppConstants.accentForegroundKey] as? String ?? "auto",
                AppConstants.accentLightKey: pair?.light ?? accentARGB(.aqua),
                AppConstants.accentDarkKey: pair?.dark ?? accentARGB(.darkAqua),
                AppConstants.fontSetKey: fontState[AppConstants.fontSetKey] as? String ?? AppConstants.fontSetFallback,
                AppConstants.fontsDirectoryKey: AppConstants.fontsURL.path,
                AppConstants.fontFamiliesKey: AppFonts.sharedFamilies,
                AppConstants.fontStateKey: fontState,
                AppConstants.glassMaterialKey: AppConstants.glassMaterialNative,
                AppConstants.highContrastKey: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
                AppConstants.prefersOpaqueGlassKey: prefersOpaqueGlass]
    }

    static func resolvedAccentNSColor(for appearance: NSAppearance, mode: String? = nil) -> NSColor {
        let accentMode = mode ?? visualPreferences[AppConstants.accentColorKey] as? String ?? AppConstants.accentSystem
        guard let swatch = accentPair(accentMode) else {
            return NSColor.controlAccentColor
        }
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let argb = dark ? swatch.dark : swatch.light
        let red = CGFloat((argb >> 16) & 0xFF) / 255
        let green = CGFloat((argb >> 8) & 0xFF) / 255
        let blue = CGFloat(argb & 0xFF) / 255
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    static func accentARGB(_ name: NSAppearance.Name) -> Int {
        var argb = 0
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            let color = NSColor.controlAccentColor.usingColorSpace(.sRGB)!
            let channel = { (value: CGFloat) in Int((value * 255).rounded()) }
            argb = channel(color.alphaComponent) << 24 | channel(color.redComponent) << 16
                | channel(color.greenComponent) << 8 | channel(color.blueComponent)
        }
        return argb
    }

    static func resolvedAppearance() -> NSAppearance? {
        let mode = visualPreferences[AppConstants.glassAppearanceKey] as? String ?? AppConstants.appearanceSystem
        guard mode != AppConstants.appearanceSystem else { return nil }
        let dark = mode == AppConstants.appearanceDark
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let name: NSAppearance.Name = highContrast
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua)
        return NSAppearance(named: name)
    }

    static func applyAppearance(to window: NSWindow) {
        window.appearance = resolvedAppearance()
    }

    @discardableResult
    static func applyAppearance(to alert: NSAlert) -> NSAlert {
        applyAppearance(to: alert.window)
        return alert
    }

    static func surfaceColor(dark: Bool) -> NSColor {
        let value = dark ? AppConstants.surfaceDark : AppConstants.surfaceLight
        return NSColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: 1)
    }

    static var prefersOpaqueGlass: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    static var windowOpacity: Double {
        visualPreferences[AppConstants.glassOpacityKey] as! Double
    }

    static let errorColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? AppConstants.errorDark : AppConstants.errorLight
    }

    static func makeGlassContainer(content: NSView, size: NSSize, cornerRadius: CGFloat) -> NativeGlassContainerView {
        NativeGlassContainerView(content: content, frame: NSRect(origin: .zero, size: size), cornerRadius: cornerRadius)
    }

    static func installContent(_ controller: FlutterViewController, in window: NSWindow,
                               edgeToEdgeTop: Bool = false, usesWindowGlass: Bool = false) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        let content = NativeGlassWindowContent(usesWindowGlass: usesWindowGlass)
        content.addChild(controller)
        window.contentViewController = content
        let view = controller.view
        view.translatesAutoresizingMaskIntoConstraints = false
        content.view.addSubview(view)
        let topAnchor = edgeToEdgeTop ? content.view.topAnchor : content.view.safeAreaLayoutGuide.topAnchor
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: content.view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: content.view.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: content.view.bottomAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
        ])
        applyAppearance(to: window)
    }

    deinit {
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        if let accentObserver { NotificationCenter.default.removeObserver(accentObserver) }
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
        channel.setMethodCallHandler(nil)
    }

    static let viewType = AppConstants.nativeGlassViewType

    static func register(with controller: FlutterViewController) {
        controller.backgroundColor = .clear
        controller.registrar(forPlugin: "NativeGlass")
            .register(NativeGlassFactory(controller: controller), withId: viewType)
    }

    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
        FlutterStandardMessageCodec.sharedInstance()
    }

    func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
        guard let parameters = args as? [String: Any],
              let radius = parameters["cornerRadius"] as? NSNumber,
              let brightness = parameters["brightness"] as? String,
              let highContrast = parameters[AppConstants.highContrastKey] as? Bool,
              let windowTint = parameters[AppConstants.windowTintKey] as? Bool else {
            preconditionFailure("NativeGlass requires cornerRadius, brightness, highContrast and windowTint")
        }
        precondition(radius.doubleValue.isFinite && radius.doubleValue >= 0)
        precondition(brightness == AppConstants.appearanceDark || brightness == AppConstants.appearanceLight)
        let appearance: NSAppearance.Name = highContrast
            ? (brightness == AppConstants.appearanceDark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (brightness == AppConstants.appearanceDark ? .darkAqua : .aqua)
        if windowTint {
            let view = NativeWindowGlassView(cornerRadius: CGFloat(radius.doubleValue))
            view.appearance = NSAppearance(named: appearance)
            view.updateTint()
            return view
        }
        let view = NativeGlassView(frame: .zero)
        view.cornerRadius = CGFloat(radius.doubleValue)
        view.appearance = NSAppearance(named: appearance)
        view.updateTint()
        return view
    }
}

final class NativeGlassView: NSGlassEffectView {
    private var appearanceObserver: NSObjectProtocol?
    private var accessibilityObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        style = .regular
        setAccessibilityElement(false)
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: AppConstants.appearanceChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateTint() }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateTint() }
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError("NativeGlassView requires factory initialization") }

    func updateTint() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let opaque = NativeGlassFactory.prefersOpaqueGlass
        tintColor = (dark ? NSColor.black : NSColor.white).withAlphaComponent(AppConstants.glassTint)
        alphaValue = opaque ? 1 : NativeGlassFactory.windowOpacity
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    deinit {
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var acceptsFirstResponder: Bool { false }
}

final class NativeWindowGlassView: NSView {
    let glassView = NSGlassEffectView(frame: .zero)
    let tintView = NSView(frame: .zero)
    private var appearanceObserver: NSObjectProtocol?
    private var accessibilityObserver: NSObjectProtocol?

    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
        glassView.style = .regular
        glassView.cornerRadius = cornerRadius
        tintView.wantsLayer = true
        tintView.layer?.cornerRadius = cornerRadius
        tintView.layer?.cornerCurve = .continuous
        for view in [glassView, tintView] {
            view.setAccessibilityElement(false)
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: AppConstants.appearanceChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateTint() }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateTint() }
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError("NativeWindowGlassView requires programmatic initialization") }

    func updateTint(opaque: Bool = NativeGlassFactory.prefersOpaqueGlass) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if opaque {
            tintView.layer?.backgroundColor = NativeGlassFactory.surfaceColor(dark: dark).cgColor
            alphaValue = 1
            return
        }
        tintView.layer?.backgroundColor = (dark ? AppConstants.windowTintDark : AppConstants.windowTintLight).cgColor
        let transparency = (1 - NativeGlassFactory.windowOpacity) / AppConstants.maximumWindowTransparency
        alphaValue = 1 - AppConstants.windowFade * transparency
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    deinit {
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}

final class NativeGlassWindowContent: NSViewController {
    let windowCanvas: NSView

    init(usesWindowGlass: Bool) {
        windowCanvas = usesWindowGlass ? NativeWindowGlassView(cornerRadius: 0) : NativeReadingCanvas(frame: .zero)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("NativeGlassWindowContent requires programmatic initialization") }

    override func loadView() {
        view = NSView()
        windowCanvas.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(windowCanvas)
        NSLayoutConstraint.activate([
            windowCanvas.topAnchor.constraint(equalTo: view.topAnchor),
            windowCanvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            windowCanvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            windowCanvas.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}

final class NativeReadingCanvas: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateReadingColor()
    }

    required init?(coder: NSCoder) { fatalError("NativeReadingCanvas requires programmatic initialization") }

    private func updateReadingColor() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = NativeGlassFactory.surfaceColor(dark: dark).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateReadingColor()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}

final class NativeGlassContainerView: NSView {
    let glassView: NativeGlassView
    let contentHolder: NSView
    let cornerRadius: CGFloat
    private var appearanceObserver: NSObjectProtocol?
    private var accessibilityObserver: NSObjectProtocol?

    init(content: NSView, frame: NSRect, cornerRadius: CGFloat) {
        self.glassView = NativeGlassView(frame: .zero)
        self.contentHolder = content
        self.cornerRadius = cornerRadius
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true

        glassView.cornerRadius = cornerRadius
        glassView.translatesAutoresizingMaskIntoConstraints = false

        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassView)
        addSubview(content)
        NSLayoutConstraint.activate([
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        syncAppearanceAndMaterial()
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: AppConstants.appearanceChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.syncAppearanceAndMaterial()
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.syncAppearanceAndMaterial()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("NativeGlassContainerView requires programmatic initialization")
    }

    deinit {
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncAppearanceAndMaterial()
    }

    func syncAppearanceAndMaterial() {
        glassView.appearance = NativeGlassFactory.resolvedAppearance()
        let dark = glassView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = NativeGlassFactory.prefersOpaqueGlass
            ? NativeGlassFactory.surfaceColor(dark: dark).cgColor : nil
    }
}

enum AppFonts {
    enum Role: String {
        case ui
        case body
        case title
    }

    private static var registered: [String: String] = [:]
    private(set) static var sharedFamilies: [String: String] = [:]
    private static var families: [Role: (latin: String, cjk: String)] = [:]
    private static let weightAxis = NSNumber(value: 0x7767_6874)
    private static let cssWeights: [(weight: NSFont.Weight, value: Double)] = [
        (.ultraLight, 100), (.thin, 200), (.light, 300), (.regular, 400),
        (.medium, 500), (.semibold, 600), (.bold, 700), (.heavy, 800), (.black, 900),
    ]

    static func update(_ state: [String: Any]) {
        let roles = state["roles"] as? [String: [String: String]] ?? [:]
        let sources = Set(roles.values.flatMap { $0.values })
        for source in registered.keys where !source.hasPrefix("asset:") && !sources.contains(source) {
            let url = URL(fileURLWithPath: source)
            if CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil) {
                registered.removeValue(forKey: source)
            }
        }
        sharedFamilies = [:]
        for source in sources {
            guard let name = family(source), !source.hasPrefix("asset:") else { continue }
            let url = URL(fileURLWithPath: source)
            let descriptor = NSFontDescriptor(fontAttributes: [.family: name])
            guard let font = NSFont(descriptor: descriptor, size: NSFont.systemFontSize),
                  let selected = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
                  selected.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() else { continue }
            sharedFamilies[url.lastPathComponent] = name
        }
        families = Dictionary(uniqueKeysWithValues: roles.compactMap { name, pair in
            guard let role = Role(rawValue: name),
                  let latin = pair["latin"].flatMap({ registered[$0] }),
                  let cjk = pair["cjk"].flatMap({ registered[$0] }) else { return nil }
            return (role, (latin, cjk))
        })
    }

    private static func family(_ source: String) -> String? {
        if let name = registered[source] { return name }
        let url: URL
        if source.hasPrefix("asset:") {
            let bundle = Bundle(identifier: "io.flutter.flutter.app") ?? .main
            guard let resources = bundle.resourceURL else { return nil }
            url = resources.appendingPathComponent(FlutterDartProject.lookupKey(forAsset: String(source.dropFirst(6)), from: bundle))
        } else {
            url = URL(fileURLWithPath: source)
        }
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first,
              let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String,
              CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) else { return nil }
        registered[source] = name
        return name
    }

    static func font(_ role: Role, size: CGFloat, weight: NSFont.Weight = .regular, monospacedDigits: Bool = false) -> NSFont {
        guard let pair = families[role] else {
            return monospacedDigits
                ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
                : .systemFont(ofSize: size, weight: weight)
        }
        let css = cssWeights.min { abs($0.weight.rawValue - weight.rawValue) < abs($1.weight.rawValue - weight.rawValue) }!.value
        let styled: [NSFontDescriptor.AttributeName: Any] = [
            .variation: [weightAxis: NSNumber(value: css)],
            .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
        ]
        let cjk = NSFontDescriptor(fontAttributes: [.family: pair.cjk]).addingAttributes(styled)
        let digits: [NSFontDescriptor.AttributeName: Any] = monospacedDigits
            ? [.featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
            ]]]
            : [:]
        let descriptor = NSFontDescriptor(fontAttributes: [.family: pair.latin])
            .addingAttributes(styled)
            .addingAttributes(digits)
            .addingAttributes([.cascadeList: [cjk]])
        return NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    @discardableResult
    static func prepare(_ alert: NSAlert) -> NSAlert {
        alert.layout()
        for case let field as NSTextField in alert.window.contentView?.subviews ?? [] {
            field.font = field.stringValue == alert.messageText
                ? font(.title, size: NSFont.systemFontSize, weight: .bold)
                : font(.ui, size: NSFont.smallSystemFontSize)
        }
        for button in alert.buttons {
            button.font = font(.ui, size: NSFont.systemFontSize)
        }
        return alert
    }

    @discardableResult
    static func apply(to menu: NSMenu) -> NSMenu {
        menu.font = font(.ui, size: NSFont.menuFont(ofSize: 0).pointSize)
        for item in menu.items {
            if let submenu = item.submenu { apply(to: submenu) }
        }
        return menu
    }
}

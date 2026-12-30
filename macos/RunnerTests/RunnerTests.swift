import Carbon
import Cocoa
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import FlutterMacOS
import ServiceManagement
import Translation
import XCTest

@testable import TranSnap

enum WindowTests {
    static func require() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["TRANSNAP_WINDOW_TESTS"] == "1",
            "会显示窗口的用例只在 TEST_RUNNER_TRANSNAP_WINDOW_TESTS=1 时运行"
        )
    }
}

private final class RejectingPasteboard: NSPasteboard {
    override func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool { false }
}

class RunnerTests: XCTestCase {
    @MainActor
    func testSharedFontSnapshotTracksRegistrationConflictAndReinstall() throws {
        let manager = FileManager.default
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("test/support/fonts/AtkinsonHyperlegibleNext.ttf")
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let previous = NativeGlassFactory.fontState
        defer {
            NativeGlassFactory.fontState = previous
            AppFonts.update(previous)
            try? manager.removeItem(at: directory)
        }
        let file = directory.appendingPathComponent(fixture.lastPathComponent)
        let duplicate = directory.appendingPathComponent("duplicate.ttf")
        try manager.copyItem(at: fixture, to: file)
        try manager.copyItem(at: fixture, to: duplicate)
        func snapshot(_ url: URL) throws -> [String: String] {
            NativeGlassFactory.fontState = [
                AppConstants.fontSetKey: "legible",
                "roles": ["ui": ["latin": url.path, "cjk": url.path]],
            ]
            AppFonts.update(NativeGlassFactory.fontState)
            let values = NativeGlassFactory.appearanceSnapshot()
            XCTAssertEqual(values[AppConstants.fontSetKey] as? String, "legible")
            return try XCTUnwrap(values[AppConstants.fontFamiliesKey] as? [String: String])
        }
        let first = try snapshot(file)
        XCTAssertEqual(first.keys.sorted(), [file.lastPathComponent])
        XCTAssertEqual(first[file.lastPathComponent], AppFonts.font(.ui, size: 14).familyName)
        XCTAssertEqual(try snapshot(file), first)
        XCTAssertTrue(CTFontManagerRegisterFontsForURL(duplicate as CFURL, .process, nil))
        let conflict = try snapshot(file)
        let actual = CTFontCopyAttribute(AppFonts.font(.ui, size: 14), kCTFontURLAttribute) as? URL
        XCTAssertEqual(conflict, actual?.lastPathComponent == file.lastPathComponent ? first : [:])
        XCTAssertTrue(CTFontManagerUnregisterFontsForURL(duplicate as CFURL, .process, nil))
        NativeGlassFactory.fontState = [:]
        AppFonts.update([:])
        XCTAssertTrue(AppFonts.sharedFamilies.isEmpty)
        try manager.removeItem(at: file)
        XCTAssertTrue(try snapshot(file).isEmpty)
        try manager.copyItem(at: fixture, to: file)
        XCTAssertEqual(try snapshot(file), first)
    }

    @MainActor
    func testImportedImageDecodePreservesPixelsOrientationAndFirstFrame() throws {
        let transparent = try ImageFixtures.solid(width: 3, height: 2, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
        let png = NSMutableData()
        let encoded = try XCTUnwrap(CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(encoded, transparent, nil)
        XCTAssertTrue(CGImageDestinationFinalize(encoded))
        let decoded = try ScreenshotWindowController.decodeImage(png as Data)
        XCTAssertEqual(decoded.width, 3)
        XCTAssertEqual(decoded.height, 2)
        XCTAssertEqual(decoded.alphaInfo, .premultipliedFirst)
        XCTAssertEqual(decoded.bitmapInfo.intersection(.byteOrderMask), .byteOrder32Little)
        let pixels = try XCTUnwrap(decoded.dataProvider?.data) as Data
        XCTAssertEqual(pixels[0], 0)
        XCTAssertEqual(pixels[1], 0)
        XCTAssertEqual(Int(pixels[2]), 128, accuracy: 1)
        XCTAssertEqual(Int(pixels[3]), 128, accuracy: 1)

        let red = try ImageFixtures.solid(width: 3, height: 2, color: .red)
        let blue = try ImageFixtures.solid(width: 3, height: 2, color: .blue)
        let gif = NSMutableData()
        let animation = try XCTUnwrap(CGImageDestinationCreateWithData(gif, UTType.gif.identifier as CFString, 2, nil))
        CGImageDestinationAddImage(animation, red, nil)
        CGImageDestinationAddImage(animation, blue, nil)
        XCTAssertTrue(CGImageDestinationFinalize(animation))
        let first = try ScreenshotWindowController.decodeImage(gif as Data)
        let firstPixels = try XCTUnwrap(first.dataProvider?.data) as Data
        XCTAssertEqual(firstPixels[2], 255)
        XCTAssertEqual(firstPixels[0], 0)

        let tiff = NSMutableData()
        let oriented = try XCTUnwrap(CGImageDestinationCreateWithData(tiff, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(oriented, red, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(oriented))
        let rotated = try ScreenshotWindowController.decodeImage(tiff as Data)
        XCTAssertEqual(rotated.width, 2)
        XCTAssertEqual(rotated.height, 3)
        XCTAssertThrowsError(try ScreenshotWindowController.decodeImage(Data("invalid".utf8)))
    }

    @MainActor
    func testClipboardImageCreatesIndependentEditorAndCancelsPendingDecode() async throws {
        try WindowTests.require()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let data = try ImageFixtures.png(width: 12, height: 8, color: .red)
        XCTAssertTrue(pasteboard.setData(data, forType: .png))
        let controller = ScreenshotWindowController(pasteboard: pasteboard)
        defer { controller.shutdown() }
        let cancelled = expectation(description: "图片取消后结束解码")
        controller.onCapturingChanged = { if !$0 { cancelled.fulfill() } }
        controller.openClipboardImage()
        controller.cancelCapture()
        await fulfillment(of: [cancelled], timeout: 10)
        controller.onCapturingChanged = nil
        var state: [String: Any]?
        controller.handle(FlutterMethodCall(methodName: AppConstants.getScreenshotMethod, arguments: nil)) {
            state = $0 as? [String: Any]
        }
        XCTAssertNil(state?["id"])
        let loaded = expectation(description: "图片解码完成")
        controller.onCapturingChanged = { if !$0 { loaded.fulfill() } }
        controller.openClipboardImage()
        await fulfillment(of: [loaded], timeout: 10)
        controller.onCapturingChanged = nil
        let window = try await waitForScreenshotEditor()
        controller.handle(FlutterMethodCall(methodName: AppConstants.getScreenshotMethod, arguments: nil)) {
            state = $0 as? [String: Any]
        }
        let id = try XCTUnwrap(state?["id"] as? String)
        XCTAssertEqual(state?["canCaptureMedia"] as? Bool, false)
        XCTAssertEqual(state?["width"] as? CGFloat, 12)
        XCTAssertEqual(state?["height"] as? CGFloat, 8)
        XCTAssertNil(controller.liveCaptureID)
        XCTAssertFalse(window.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(controller.isCurrentCapture(id))
        window.close()
        XCTAssertFalse(controller.isCurrentCapture(id))
    }
    @MainActor
    private func waitForScreenshotEditor() async throws -> NSWindow {
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            NSApp.windows.contains { $0 is ScreenshotPanel && $0.isVisible }
        }, object: nil)
        await fulfillment(of: [visible], timeout: 6)
        return try XCTUnwrap(NSApp.windows.first { $0 is ScreenshotPanel && $0.isVisible })
    }

    @MainActor
    func testGlassTitlebarAppearanceAndContentLayout() throws {
        let previous = AppPreferences.store.object(forKey: AppConstants.preferencesKey)
        defer {
            if let previous { AppPreferences.store.set(previous, forKey: AppConstants.preferencesKey) }
            else { AppPreferences.store.removeObject(forKey: AppConstants.preferencesKey) }
        }
        let engine = FlutterEngine(name: "glass-window-test", project: nil, allowHeadlessExecution: false)
        defer { WindowEngine.shutDown(engine) }
        let flutter = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 720),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        NativeGlassFactory.installContent(flutter, in: window)
        let content = try XCTUnwrap(window.contentViewController as? NativeGlassWindowContent)
        for (mode, opacity) in [("dark", 0.2), ("light", 0.9), ("system", 0.8)] {
            AppPreferences.store.set([AppConstants.glassAppearanceKey: mode, AppConstants.glassOpacityKey: opacity], forKey: AppConstants.preferencesKey)
            NativeGlassFactory.applyAppearance(to: window)
            XCTAssertEqual(window.appearance?.name, mode == "system" ? nil : (mode == "dark" ? NSAppearance.Name.darkAqua : NSAppearance.Name.aqua))
            XCTAssertEqual(content.windowCanvas.alphaValue, 1)
            let expected: [CGFloat] = mode == "dark" ? [28, 29, 32] : [246, 247, 248]
            if mode != "system" {
                let canvasColor = try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(content.windowCanvas.layer?.backgroundColor)))
                let srgb = try XCTUnwrap(canvasColor.usingColorSpace(.sRGB))
                for (component, value) in zip([srgb.redComponent, srgb.greenComponent, srgb.blueComponent], expected) {
                    XCTAssertEqual(component * 255, value, accuracy: 0.5)
                }
            }
            XCTAssertEqual(flutter.view.alphaValue, 1)
            window.setContentSize(NSSize(width: 620, height: 540))
            content.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.windowCanvas.frame, content.view.bounds)
            XCTAssertEqual(flutter.view.frame.maxY, window.contentLayoutRect.maxY, accuracy: 0.5)
            XCTAssertNil(content.windowCanvas.hitTest(.zero))
            XCTAssertEqual(flutter.view.frame.width, content.windowCanvas.frame.width, accuracy: 0.5)
        }
    }

    @MainActor
    func testWindowGlassCoversTheTitlebarBelowOpaqueFlutterContent() throws {
        let engine = FlutterEngine(name: "glass-window-material-test", project: nil, allowHeadlessExecution: false)
        defer { WindowEngine.shutDown(engine) }
        let flutter = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
        let delegate = AuxiliaryWindowController.settings()
        let window = WindowEngine.makeWindow(flutter: flutter, title: "", size: NSSize(width: 760, height: 640),
                                             minSize: nil, delegate: delegate, fullSizeTitlebar: true, usesWindowGlass: true)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentViewController as? NativeGlassWindowContent)
        let container = try XCTUnwrap(content.windowCanvas as? NativeWindowGlassView)
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor, .clear)
        XCTAssertEqual(content.view.subviews, [container, flutter.view])
        XCTAssertEqual(container.subviews, [container.glassView, container.tintView])
        XCTAssertEqual(container.glassView.style, .regular)
        XCTAssertNil(container.glassView.tintColor)
        XCTAssertEqual(container.tintView.layer?.cornerRadius, container.glassView.cornerRadius)
        XCTAssertNil(container.hitTest(.zero))
        for size in [NSSize(width: 760, height: 640), NSSize(width: 920, height: 720)] {
            window.setContentSize(size)
            content.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(container.frame, content.view.bounds)
            XCTAssertEqual(container.glassView.frame, container.bounds)
            XCTAssertEqual(container.tintView.frame, container.bounds)
            XCTAssertEqual(flutter.view.frame, content.view.bounds)
            XCTAssertEqual(flutter.view.alphaValue, 1)
            XCTAssertEqual(window.alphaValue, 1)
        }
    }

    @MainActor
    func testOverlayTintLayerAndControlApplyIndependentOpacityRules() throws {
        let previous = NativeGlassFactory.preview
        defer { NativeGlassFactory.preview = previous }
        let engine = FlutterEngine(name: "glass-overlay-test", project: nil, allowHeadlessExecution: false)
        defer { WindowEngine.shutDown(engine) }
        let flutter = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
        let factory = NativeGlassFactory(controller: flutter)
        for dark in [false, true] {
            var arguments: [String: Any] = [
                "cornerRadius": AppConstants.overlayCardCornerRadius,
                "brightness": dark ? AppConstants.appearanceDark : AppConstants.appearanceLight,
                AppConstants.highContrastKey: false,
                AppConstants.windowTintKey: true,
            ]
            let container = try XCTUnwrap(factory.create(withViewIdentifier: 0, arguments: arguments) as? NativeWindowGlassView)
            arguments[AppConstants.windowTintKey] = false
            let control = try XCTUnwrap(factory.create(withViewIdentifier: 1, arguments: arguments) as? NativeGlassView)
            container.setFrameSize(NSSize(width: 360, height: 240))
            XCTAssertEqual(container.subviews, [container.glassView, container.tintView])
            XCTAssertEqual(container.glassView.frame, container.bounds)
            XCTAssertEqual(container.tintView.frame, container.bounds)
            XCTAssertEqual(container.glassView.cornerRadius, AppConstants.overlayCardCornerRadius)
            XCTAssertEqual(container.tintView.layer?.cornerRadius, container.glassView.cornerRadius)
            XCTAssertNil(container.glassView.tintColor)
            for (opacity, alpha) in [(0.9, 0.93125), (0.55, 0.690625), (0.2, 0.45)] {
                NativeGlassFactory.preview[AppConstants.glassOpacityKey] = opacity
                container.updateTint(opaque: false)
                XCTAssertEqual(container.alphaValue, alpha, accuracy: 0.0001)
                XCTAssertEqual(container.glassView.alphaValue, 1)
                XCTAssertEqual(container.tintView.alphaValue, 1)
                let tint = try XCTUnwrap(container.tintView.layer?.backgroundColor)
                let color = try XCTUnwrap(NSColor(cgColor: tint)?.usingColorSpace(.sRGB))
                XCTAssertEqual(color.alphaComponent, dark ? 0.60 : 0.66, accuracy: 0.0001)
                XCTAssertEqual(color.redComponent * 255, dark ? 28 : 250, accuracy: 0.001)
                XCTAssertEqual(color.greenComponent * 255, dark ? 29 : 250, accuracy: 0.001)
                XCTAssertEqual(color.blueComponent * 255, dark ? 33 : 252, accuracy: 0.001)
                container.updateTint(opaque: true)
                XCTAssertEqual(container.alphaValue, 1)
                XCTAssertEqual(container.tintView.layer?.backgroundColor, NativeGlassFactory.surfaceColor(dark: dark).cgColor)
                XCTAssertEqual(container.tintView.layer?.backgroundColor?.alpha, 1)
                control.updateTint()
                XCTAssertEqual(control.alphaValue, NativeGlassFactory.prefersOpaqueGlass ? 1 : opacity, accuracy: 0.0001)
                XCTAssertEqual(control.tintColor, (dark ? NSColor.black : NSColor.white).withAlphaComponent(0.16))
            }
        }
    }

    @MainActor
    func testCurrentPreferencesDefaultAndClampOnlyTheStoredGlassOpacity() throws {
        let store = AppPreferences.store
        let preferencesKey = AppConstants.preferencesKey
        let opacityKey = AppConstants.glassOpacityKey
        let previous = store.object(forKey: preferencesKey)
        defer {
            if let previous { store.set(previous, forKey: preferencesKey) }
            else { store.removeObject(forKey: preferencesKey) }
        }
        store.removeObject(forKey: preferencesKey)
        XCTAssertEqual(AppPreferences.current[opacityKey] as? Double, 0.8)

        let cases: [(stored: Any?, expected: Double)] = [
            (nil, 0.8), ("0.55", 0.8), (true, 0.8), (Double.nan, 0.8),
            (0, 0.2), (0.2, 0.2), (0.55, 0.55), (0.9, 0.9), (1, 0.9),
        ]
        for (stored, expected) in cases {
            var preferences: [String: Any] = [AppConstants.glassAppearanceKey: AppConstants.appearanceDark]
            preferences[opacityKey] = stored
            store.set(preferences, forKey: preferencesKey)
            let current = AppPreferences.current
            XCTAssertEqual(try XCTUnwrap(current[opacityKey] as? Double), expected)
            XCTAssertEqual(current[AppConstants.glassAppearanceKey] as? String, AppConstants.appearanceDark)
        }
    }

    @MainActor
    func testScreenshotIdleReleaseRestartsEngineAndPreservesHiddenActiveCapture() async throws {
        try WindowTests.require()
        let controller = ScreenshotWindowController()
        defer { controller.shutdown() }
        controller.prewarm()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            NSApp.windows.contains { $0 is ScreenshotPanel && $0.delegate === controller }
        }, object: nil)
        await fulfillment(of: [ready], timeout: 6)
        let warmPanel = try XCTUnwrap(NSApp.windows.first { $0 is ScreenshotPanel && $0.delegate === controller })
        let warmEngine = try XCTUnwrap((warmPanel.contentViewController as? FlutterViewController)?.engine)
        XCTAssertFalse(warmPanel.isVisible)
        let delay = AppConstants.screenshotEngineIdleReleaseDelay
        let idle = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in warmPanel.contentViewController == nil }, object: nil)
        await fulfillment(of: [idle], timeout: delay + 2)

        let image = try ImageFixtures.solid(width: 80, height: 60, color: .blue)
        controller.seedCaptureForTesting(image: image, id: "first", width: 80, height: 60, showEditor: true)
        let panel = try await waitForScreenshotEditor()
        let flutter = try XCTUnwrap(panel.contentViewController as? FlutterViewController)
        XCTAssertTrue(panel.delegate === controller)
        XCTAssertFalse(flutter.engine === warmEngine)
        panel.close()
        controller.seedCaptureForTesting(image: image, id: "second", width: 80, height: 60, showEditor: true)
        controller.hideForCapture()
        try await Task.sleep(for: .seconds(delay + 0.5))
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(controller.isCurrentCapture("second"))
        XCTAssertTrue(panel.contentViewController === flutter)
        controller.restoreAfterCapturePreparation()
        XCTAssertTrue(panel.isVisible)
        panel.close()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in panel.contentViewController == nil }, object: nil)
        await fulfillment(of: [closed], timeout: delay + 2)
    }

    @MainActor
    func testScreenshotPendingStartupCancellationKeepsOnlyLatestDraft() async throws {
        try WindowTests.require()
        let controller = ScreenshotWindowController(pasteboard: NSPasteboard.withUniqueName())
        defer { controller.shutdown() }
        let image = try ImageFixtures.solid(width: 80, height: 60, color: .blue)
        for id in ["cancel-pending", "capture-pending"] {
            controller.seedCaptureForTesting(image: image, id: id, width: 80, height: 60, showEditor: true)
            if id == "cancel-pending" { controller.cancelCapture() }
            else { controller.closeForCapture() }
            XCTAssertFalse(controller.isCurrentCapture(id))
        }
        controller.seedCaptureForTesting(image: image, id: "latest", width: 80, height: 60, showEditor: true)
        _ = try await waitForScreenshotEditor()
        var state: [String: Any]?
        controller.handle(FlutterMethodCall(methodName: AppConstants.getScreenshotMethod, arguments: nil)) {
            state = $0 as? [String: Any]
        }
        XCTAssertEqual(state?["id"] as? String, "latest")
        let token = try XCTUnwrap(state?[AppConstants.screenshotPixelTokenKey] as? Int64)
        let data = try XCTUnwrap(copyScreenshotPixels(token)?.takeRetainedValue())
        XCTAssertEqual(data as Data, image.dataProvider?.data as Data?)
        XCTAssertEqual(state?["rowBytes"] as? Int, image.bytesPerRow)
        XCTAssertEqual(NSApp.windows.filter { $0 is ScreenshotPanel && $0.isVisible }.count, 1)
    }

    @MainActor
    func testCaptureShutdownCancelsPendingWarmup() async {
        let screenshot = ScreenshotWindowController(pasteboard: NSPasteboard.withUniqueName())
        let capture = CaptureWindowController(screenshot: screenshot)
        let before = Set(NSApp.windows.filter { $0 is NSPanel && $0.styleMask.contains(.nonactivatingPanel) && $0.windowNumber > 0 }.map(\.windowNumber))
        capture.prepareControls()
        capture.prepareControls()
        await capture.shutdown()
        await Task.yield()
        let after = Set(NSApp.windows.filter { $0 is NSPanel && $0.styleMask.contains(.nonactivatingPanel) && $0.windowNumber > 0 }.map(\.windowNumber))
        XCTAssertTrue(after.subtracting(before).isEmpty)
        XCTAssertEqual(capture.service.phase, .idle)
        screenshot.shutdown()
    }

    @MainActor
    func testCapturePreviewKeepsHiddenControlsUntilIdleAndRecreatesThem() async throws {
        let bridge = MacPlatformBridge.register(with: Messenger(), overlay: OverlayPanelController(),
                                                selectionMonitor: SelectionMonitor())
        let screenshot = bridge.screenshot
        let delay: TimeInterval = 0.1
        let capture = CaptureWindowController(screenshot: screenshot, idleReleaseDelay: delay)
        bridge.capture = capture
        defer { bridge.screenshot.shutdown() }
        let image = try ImageFixtures.solid(width: 80, height: 60, color: .blue)
        screenshot.seedCaptureForTesting(image: image, id: "preview", width: 80, height: 60)
        func preview(_ expanded: Bool) {
            screenshot.handle(FlutterMethodCall(methodName: AppConstants.previewCaptureTargetMethod,
                arguments: ["id": "preview", "kind": CaptureTarget.region.rawValue, "expanded": expanded])) {
                XCTAssertNil($0)
            }
        }
        func controls() async throws -> NSWindow {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                NSApp.windows.contains { $0.delegate === capture }
            }, object: nil)
            await fulfillment(of: [ready], timeout: 6)
            return try XCTUnwrap(NSApp.windows.first { $0.delegate === capture })
        }
        preview(true)
        let panel = try await controls()
        XCTAssertFalse(panel.isVisible)
        preview(false)
        preview(true)
        try await Task.sleep(for: .seconds(delay + 0.5))
        XCTAssertNotNil(panel.contentViewController)
        preview(false)
        let released = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            panel.contentViewController == nil
        }, object: nil)
        await fulfillment(of: [released], timeout: delay + 3)
        preview(true)
        let recreated = try await controls()
        XCTAssertFalse(recreated === panel)
        XCTAssertEqual(capture.service.phase, .idle)
        await capture.shutdown()
    }

    @MainActor
    func testScreenshotDiagonalCursorUsesNativeFrameResize() async throws {
        try WindowTests.require()
        let controller = ScreenshotWindowController(pasteboard: NSPasteboard.withUniqueName())
        defer { controller.shutdown(); NSCursor.arrow.set() }
        let image = try ImageFixtures.solid(width: 80, height: 60, color: .white)
        controller.seedCaptureForTesting(image: image, id: "diagonal", width: 80, height: 60, showEditor: true)
        _ = try await waitForScreenshotEditor()
        for (direction, position) in [(AppConstants.resizeNorthWestSouthEast, NSCursor.FrameResizePosition.topLeft), (AppConstants.resizeNorthEastSouthWest, .topRight)] {
            NSCursor.arrow.set()
            var response: Any?
            controller.handle(FlutterMethodCall(methodName: AppConstants.setResizeCursorMethod, arguments: ["direction": direction])) { response = $0 }
            XCTAssertNil(response)
            let expected = NSCursor.frameResize(position: position, directions: .all)
            XCTAssertEqual(NSCursor.current.image.tiffRepresentation, expected.image.tiffRepresentation)
            XCTAssertEqual(NSCursor.current.hotSpot, expected.hotSpot)
            XCTAssertNotEqual(NSCursor.current.image.tiffRepresentation, NSCursor.arrow.image.tiffRepresentation)
        }
        var invalid: Any?
        controller.handle(FlutterMethodCall(methodName: AppConstants.setResizeCursorMethod, arguments: ["direction": "unknown"])) { invalid = $0 }
        XCTAssertTrue(invalid is FlutterError)
        controller.handle(FlutterMethodCall(methodName: AppConstants.closeScreenshotMethod, arguments: nil)) { _ in }
        XCTAssertEqual(NSCursor.current.image.tiffRepresentation, NSCursor.arrow.image.tiffRepresentation)
        controller.handle(FlutterMethodCall(methodName: AppConstants.setResizeCursorMethod, arguments: ["direction": AppConstants.resizeNorthWestSouthEast])) { _ in }
        XCTAssertEqual(NSCursor.current.image.tiffRepresentation, NSCursor.arrow.image.tiffRepresentation)
    }

    @MainActor
    func testScreenshotConfiguredShortcutConsumesOnlyItsScope() async throws {
        try WindowTests.require()
        let previous = AppPreferences.store.object(forKey: AppConstants.preferencesKey)
        defer {
            if let previous { AppPreferences.store.set(previous, forKey: AppConstants.preferencesKey) }
            else { AppPreferences.store.removeObject(forKey: AppConstants.preferencesKey) }
        }
        AppPreferences.store.set([String: Any](), forKey: AppConstants.preferencesKey)
        let controller = ScreenshotWindowController(pasteboard: NSPasteboard.withUniqueName())
        defer { controller.shutdown() }
        let image = try ImageFixtures.solid(width: 80, height: 60, color: .white)
        controller.seedCaptureForTesting(image: image, id: "shortcut", width: 80, height: 60, showEditor: true)
        _ = try await waitForScreenshotEditor()
        var preferences = AppPreferences.store.dictionary(forKey: AppConstants.preferencesKey)!
        let drawing: [String: Any] = ["shape": "filledCircle", "brushMode": "mosaic", "tools": ["arrow": ["color": 0xFF007AFF, "width": 5]]]
        preferences[AppConstants.screenshotDrawingKey] = drawing
        AppPreferences.store.set(preferences, forKey: AppConstants.preferencesKey)
        var snapshot: [String: Any]?
        controller.handle(FlutterMethodCall(methodName: AppConstants.getScreenshotMethod, arguments: nil)) { snapshot = $0 as? [String: Any] }
        XCTAssertEqual(snapshot?[AppConstants.screenshotDrawingKey] as? NSDictionary, drawing as NSDictionary)

        let one = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 18, keyDown: true))
        let two = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 19, keyDown: true))
        two.flags = .maskCommand
        XCTAssertNil(controller.filterScreenshotEvent(one))
        XCTAssertNil(controller.filterScreenshotEvent(two))
        let seven = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 26, keyDown: true))
        XCTAssertNil(controller.filterScreenshotEvent(seven))
        let equal = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 24, keyDown: true))
        XCTAssertNil(controller.filterScreenshotEvent(equal))
        let keypadEqual = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 81, keyDown: true))
        XCTAssertTrue(controller.filterScreenshotEvent(keypadEqual) === keypadEqual)
        let tab = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: AppConstants.tabKeyCode, keyDown: true))
        tab.flags = []
        XCTAssertNil(controller.filterScreenshotEvent(tab))
        let shifted = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 18, keyDown: true))
        shifted.flags = .maskShift
        XCTAssertTrue(controller.filterScreenshotEvent(shifted) === shifted)
        controller.handle(FlutterMethodCall(methodName: AppConstants.screenshotTextInputMethod, arguments: ["id": "shortcut", "active": true])) { _ in }
        XCTAssertTrue(controller.filterScreenshotEvent(one) === one)
        XCTAssertTrue(controller.filterScreenshotEvent(equal) === equal)
        XCTAssertTrue(controller.filterScreenshotEvent(tab) === tab)
        controller.handle(FlutterMethodCall(methodName: AppConstants.screenshotTextInputMethod, arguments: ["id": "shortcut", "active": false])) { _ in }
        controller.handle(FlutterMethodCall(methodName: AppConstants.screenshotTextInputMethod, arguments: ["id": "stale", "active": true])) { _ in }
        XCTAssertNil(controller.filterScreenshotEvent(two))
        controller.shutdown()
        XCTAssertTrue(controller.filterScreenshotEvent(one) === one)
    }

    @MainActor
    func testScreenshotKeysPreserveTypingAndTextEditing() async throws {
        try WindowTests.require()
        let controller = ScreenshotWindowController(pasteboard: NSPasteboard.withUniqueName())
        defer { controller.shutdown() }
        let image = try ImageFixtures.solid(width: 80, height: 60, color: .white)
        controller.seedCaptureForTesting(image: image, id: "typing", width: 80, height: 60, showEditor: true)
        _ = try await waitForScreenshotEditor()
        for repeated in [false, true] {
            let typed = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
            typed.setIntegerValueField(.keyboardEventAutorepeat, value: repeated ? 1 : 0)
            XCTAssertTrue(controller.filterScreenshotEvent(typed) === typed)
        }
        controller.handle(FlutterMethodCall(methodName: AppConstants.screenshotTextInputMethod, arguments: ["id": "typing", "active": true])) { _ in }
        let undo = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 6, keyDown: true))
        undo.flags = .maskCommand
        XCTAssertTrue(controller.filterScreenshotEvent(undo) === undo)
        let enter = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: true))
        XCTAssertTrue(controller.filterScreenshotEvent(enter) === enter)
        controller.shutdown()
        XCTAssertTrue(controller.filterScreenshotEvent(enter) === enter)
    }

    @MainActor
    func testLongScreenshotResultWindowShowsAndSavesAfterCapture() async throws {
        try WindowTests.require()
        let screenshot = ScreenshotWindowController(pasteboard: NSPasteboard.withUniqueName())
        let controller = CaptureWindowController(screenshot: screenshot)
        let root = URL(fileURLWithPath: try XCTUnwrap(AppPreferences.store.string(forKey: AppConstants.screenshotSaveDirectoryKey)))
        let oldPolicy = NSApp.activationPolicy()
        addTeardownBlock { @MainActor in
            await controller.shutdown()
            screenshot.shutdown()
            if NSApp.activationPolicy() != oldPolicy { _ = NSApp.setActivationPolicy(oldPolicy) }
            try? FileManager.default.removeItem(at: root)
        }
        _ = NSApp.setActivationPolicy(.accessory)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
        let png = try ImageFixtures.png(width: 200, height: 2000, color: .white)
        for _ in 0...1 {
            let token = controller.service.id
            let editorsBefore = NSApp.windows.filter { $0 is ScreenshotPanel && $0.isVisible }.count
            controller.service.publishFinishedScroll(png: png, width: 200, height: 2000, frames: 3,
                failure: "相邻画面缺少稳定的重叠内容，请减小单次滚动幅度或避开动态内容。已保留确认部分。", token: token)
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                NSApp.windows.contains { $0.title == "长截图 · 200 × 2000" && $0.isVisible }
            }, object: nil)
            await fulfillment(of: [visible], timeout: 6)
            let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "长截图 · 200 × 2000" && $0.isVisible })
            XCTAssertEqual(panel.level, .normal)
            XCTAssertTrue(panel.styleMask.contains(.titled))
            XCTAssertFalse(panel.styleMask.contains(.nonactivatingPanel))
            XCTAssertEqual(NSApp.activationPolicy(), .regular)
            XCTAssertTrue(panel.canBecomeKey)
            XCTAssertTrue(try XCTUnwrap(panel.screen).visibleFrame.contains(panel.frame))
            XCTAssertEqual(NSApp.windows.filter { $0 is ScreenshotPanel && $0.isVisible }.count, editorsBefore)
            XCTAssertEqual(controller.service.phase, .imageReady)
            XCTAssertEqual((controller.service.snapshot()["imageBytes"] as? FlutterStandardTypedData)?.data, png)
            let copied = expectation(description: "复制长图")
            controller.handle(FlutterMethodCall(methodName: AppConstants.copyScreenshotMethod, arguments: ["id": token])) { value in
                XCTAssertFalse(value is FlutterError)
                copied.fulfill()
            }
            await fulfillment(of: [copied], timeout: 3)
            XCTAssertEqual(NSPasteboard.general.data(forType: .png), png)
            let saved = expectation(description: "保存长图")
            var path: String?
            controller.handle(FlutterMethodCall(methodName: AppConstants.saveScreenshotMethod,
                arguments: ["id": token, "name": "长截图.png"])) {
                path = ($0 as? [String: Any])?["savedPath"] as? String
                saved.fulfill()
            }
            await fulfillment(of: [saved], timeout: 3)
            let file = try XCTUnwrap(path)
            XCTAssertTrue(file.hasPrefix(root.appendingPathComponent("截图").path + "/"))
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: file)), png)
            let ended = expectation(description: "红按钮关闭")
            controller.onActiveChanged = { active in
                if !active && controller.service.id != token { ended.fulfill() }
            }
            try XCTUnwrap(panel.standardWindowButton(.closeButton)).performClick(nil)
            await fulfillment(of: [ended], timeout: 3)
            XCTAssertFalse(panel.isVisible)
            XCTAssertEqual(controller.service.phase, .idle)
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file))
            controller.onActiveChanged = nil
        }
    }

    @MainActor
    func testScreenshotEscapeClosesRecognitionCardBeforeEditor() async throws {
        try WindowTests.require()
        let overlay = OverlayPanelController()
        let bridge = MacPlatformBridge.register(with: Messenger(), overlay: overlay, selectionMonitor: SelectionMonitor())
        let controller = bridge.screenshot
        defer {
            bridge.invalidateSelection(eventType: AppConstants.escapePressedMethod)
            controller.shutdown()
        }
        let id = "recognition"
        let image = try ImageFixtures.solid(width: 80, height: 60, color: .blue)
        controller.seedCaptureForTesting(image: image, id: id, width: 80, height: 60, showEditor: true)
        let panel = try await waitForScreenshotEditor()
        var sessionId: String?
        _ = bridge.onListen(withArguments: nil) { event in
            sessionId = (event as? [String: Any])?["sessionId"] as? String
        }
        controller.handle(FlutterMethodCall(methodName: AppConstants.showRecognizedTextMethod, arguments: [
            "id": id, "text": "识别结果", "codes": [],
        ])) { XCTAssertNil($0) }
        bridge.handle(FlutterMethodCall(methodName: AppConstants.showOverlayMethod, arguments: [
            "sessionId": try XCTUnwrap(sessionId), "x": 300.0, "y": 500.0, "width": 720.0, "height": 420.0,
        ])) { XCTAssertNil($0) }
        XCTAssertTrue(overlay.isPanelVisible)
        XCTAssertEqual(bridge.recognitionCaptureId, id)

        let escape = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: AppConstants.escapeKeyCode, keyDown: true))
        let prematureClose = XCTNSNotificationExpectation(name: NSWindow.willCloseNotification, object: panel)
        prematureClose.isInverted = true
        XCTAssertNil(controller.filterScreenshotEvent(escape))
        await fulfillment(of: [prematureClose], timeout: 0.5)
        XCTAssertFalse(overlay.isPanelVisible)
        XCTAssertNil(bridge.recognitionCaptureId)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(controller.isCurrentCapture(id))

        XCTAssertNil(controller.filterScreenshotEvent(escape))
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !controller.isCurrentCapture(id) && !panel.isVisible
        }, object: nil)
        await fulfillment(of: [closed], timeout: 2)
        XCTAssertFalse(overlay.isPanelVisible)
    }

    @MainActor
    func testScreenshotEscapeClosesColdWarmAndReusedEditor() async throws {
        try WindowTests.require()
        let board = NSPasteboard.withUniqueName()
        let controller = ScreenshotWindowController(pasteboard: board)
        defer { controller.shutdown(); board.releaseGlobally() }
        let image = try ImageFixtures.solid(width: 80, height: 60, color: NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1))
        for phase in ["cold", "warm", "reused"] {
            board.clearContents()
            board.setString("unchanged", forType: .string)
            controller.seedCaptureForTesting(image: image, id: phase, width: 80, height: 60, showEditor: true)
            _ = try await waitForScreenshotEditor()
            if phase == "warm" { try await Task.sleep(nanoseconds: 500_000_000) }
            let panel = try XCTUnwrap(NSApp.windows.first { $0 is ScreenshotPanel && $0.isVisible })
            panel.makeFirstResponder(nil)
            panel.resignKey()
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
            ))
            XCTAssertNil(controller.filterScreenshotEvent(try XCTUnwrap(event.cgEvent)))
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !controller.isCurrentCapture(phase) && !panel.isVisible
            }, object: nil)
            await fulfillment(of: [closed], timeout: 2)
            XCTAssertEqual(board.string(forType: .string), "unchanged")
            XCTAssertNil(board.data(forType: .png))
        }
    }

    @MainActor
    func testScreenshotReturnCopiesImageAndClosesFromNativeRoute() async throws {
        try WindowTests.require()
        let board = NSPasteboard.withUniqueName()
        let controller = ScreenshotWindowController(pasteboard: board)
        defer { controller.shutdown(); board.releaseGlobally() }
        let image = try ImageFixtures.solid(width: 80, height: 60, color: NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1))
        for keyCode: UInt16 in [36, 76] {
            let id = "return-\(keyCode)"
            board.clearContents()
            controller.seedCaptureForTesting(image: image, id: id, width: 80, height: 60, showEditor: true)
            _ = try await waitForScreenshotEditor()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let panel = try XCTUnwrap(NSApp.windows.first { $0 is ScreenshotPanel && $0.isVisible })
            panel.makeFirstResponder(nil)
            panel.resignKey()
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: keyCode
            ))
            XCTAssertNil(controller.filterScreenshotEvent(try XCTUnwrap(event.cgEvent)))
            let completed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                board.data(forType: .png) != nil && !controller.isCurrentCapture(id) && !panel.isVisible
            }, object: nil)
            await fulfillment(of: [completed], timeout: 2)
            let copied = try XCTUnwrap(board.data(forType: .png))
            let decoded = try XCTUnwrap(NSBitmapImageRep(data: copied))
            XCTAssertEqual(decoded.pixelsWide, 80)
            XCTAssertEqual(decoded.pixelsHigh, 60)
            let color = try XCTUnwrap(decoded.colorAt(x: 40, y: 30)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(color.redComponent, 0.95)
            XCTAssertLessThan(color.blueComponent, 0.05)
        }
    }

    @MainActor
    func testScreenshotPinShortcutPreservesImageAndClosesWithoutCopyOrSave() async throws {
        try WindowTests.require()
        let defaults = AppPreferences.store
        let previousPreferences = defaults.object(forKey: AppConstants.preferencesKey)
        let previousDirectory = defaults.object(forKey: AppConstants.screenshotSaveDirectoryKey)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ScreenshotPin-01a17aec-c9a5-72f3-b897-aa5e2c2e720d-\(UUID().uuidString)", isDirectory: true
        )
        let board = NSPasteboard.withUniqueName()
        let controller = ScreenshotWindowController(pasteboard: board)
        defer {
            controller.shutdown()
            board.releaseGlobally()
            if let previousPreferences { defaults.set(previousPreferences, forKey: AppConstants.preferencesKey) }
            else { defaults.removeObject(forKey: AppConstants.preferencesKey) }
            if let previousDirectory { defaults.set(previousDirectory, forKey: AppConstants.screenshotSaveDirectoryKey) }
            else { defaults.removeObject(forKey: AppConstants.screenshotSaveDirectoryKey) }
            try? FileManager.default.removeItem(at: root)
        }
        var preferences = previousPreferences as? [String: Any] ?? [:]
        preferences[AppConstants.screenshotToolbarColumnsKey] = nil
        defaults.set(preferences, forKey: AppConstants.preferencesKey)
        defaults.set(root.path, forKey: AppConstants.screenshotSaveDirectoryKey)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sentinel = root.appendingPathComponent("existing.bin")
        let savedContents = Data([0, 1, 2, 255])
        try savedContents.write(to: sentinel)
        let existingFiles = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        let clipboardImage = try ImageFixtures.png(width: 2, height: 3, color: .blue)
        XCTAssertTrue(board.setData(clipboardImage, forType: .png))
        XCTAssertTrue(board.setString("clipboard stays unchanged", forType: .string))
        let clipboardChangeCount = board.changeCount
        let image = try ImageFixtures.solid(width: 80, height: 60, color: NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1))
        let id = "pin-shortcut"
        controller.seedCaptureForTesting(image: image, id: id, width: 80, height: 60, showEditor: true)
        _ = try await waitForScreenshotEditor()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let panel = try XCTUnwrap(NSApp.windows.first { $0 is ScreenshotPanel && $0.isVisible })
        XCTAssertTrue(controller.isCurrentCapture(id))
        XCTAssertEqual(controller.pins.count, 0)
        panel.makeFirstResponder(nil)
        panel.resignKey()
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "6",
            charactersIgnoringModifiers: "6", isARepeat: false, keyCode: 22
        ))
        XCTAssertNil(controller.filterScreenshotEvent(try XCTUnwrap(event.cgEvent)))
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controller.pins.count == 1 && !controller.isCurrentCapture(id) && !panel.isVisible
        }, object: nil)
        await fulfillment(of: [completed], timeout: 2)
        let pin = try XCTUnwrap(controller.pins.firstPanel)
        XCTAssertTrue(pin.isVisible)
        let decoded = try XCTUnwrap(pin.imageViewForTesting.image?.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(decoded.pixelsWide, 80)
        XCTAssertEqual(decoded.pixelsHigh, 60)
        let original = NSBitmapImageRep(cgImage: image)
        XCTAssertEqual(try XCTUnwrap(decoded.colorSpace.iccProfileData),
                       try XCTUnwrap(original.colorSpace.iccProfileData))
        let fullChannel = (1 << decoded.bitsPerSample) - 1
        for (x, y) in [(0, 0), (79, 0), (0, 59), (79, 59), (40, 30)] {
            var samples = [Int](repeating: 0, count: decoded.samplesPerPixel)
            decoded.getPixel(&samples, atX: x, y: y)
            XCTAssertEqual(samples, [fullChannel, 0, 0, fullChannel])
        }
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(controller.isCurrentCapture(id))
        XCTAssertEqual(board.changeCount, clipboardChangeCount)
        XCTAssertEqual(board.data(forType: .png), clipboardImage)
        XCTAssertEqual(board.string(forType: .string), "clipboard stays unchanged")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), existingFiles)
        XCTAssertEqual(try Data(contentsOf: sentinel), savedContents)
    }


    @MainActor
    func testCopyReadRestoresClipboardAfterCancellationAndRunsOneAtATime() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let selection = "First paragraph.\r\n\r\n  Second paragraph."
        board.setString("original clipboard", forType: .string)
        let copied = await AccessibilitySelection.readByCopyingSelection(pasteboard: board, copy: {
            board.clearContents()
            board.setString(selection, forType: .string)
        })
        XCTAssertEqual(copied, .text(selection))
        XCTAssertEqual(board.string(forType: .string), "original clipboard")

        let file = await AccessibilitySelection.readByCopyingSelection(pasteboard: board, copy: {
            let item = NSPasteboardItem()
            item.setString("file:///tmp/example.txt", forType: .fileURL)
            item.setString("example.txt", forType: .string)
            board.clearContents()
            board.writeObjects([item])
        })
        XCTAssertEqual(file, .file)
        XCTAssertEqual(board.string(forType: .string), "original clipboard")

        let requested = expectation(description: "copy requested")
        let pending = Task {
            await AccessibilitySelection.readByCopyingSelection(pasteboard: board, copy: { requested.fulfill() })
        }
        await fulfillment(of: [requested], timeout: 1)
        pending.cancel()
        board.clearContents()
        board.setString(selection, forType: .string)
        let next = Task {
            await AccessibilitySelection.readByCopyingSelection(pasteboard: board, copy: {
                XCTAssertEqual(board.string(forType: .string), "original clipboard")
                board.clearContents()
                board.setString("next selection", forType: .string)
            })
        }
        let cancelled = await pending.value
        XCTAssertEqual(cancelled, .unavailable)
        let following = await next.value
        XCTAssertEqual(following, .text("next selection"))
        XCTAssertEqual(board.string(forType: .string), "original clipboard")

        board.clearContents()
        board.setString("new user clipboard", forType: .string)
        let unchanged = await AccessibilitySelection.readByCopyingSelection(pasteboard: board, copy: {})
        XCTAssertEqual(unchanged, .unavailable)
        XCTAssertEqual(board.string(forType: .string), "new user clipboard")
    }

    @MainActor
    func testCopyReadWaitsForTextAfterClearAndRestoresRepeatedText() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("original clipboard", forType: .string)

        let requested = expectation(description: "copy requested")
        let reading = Task {
            await AccessibilitySelection.readByCopyingSelection(pasteboard: board, copy: {
                board.clearContents()
                requested.fulfill()
            })
        }
        await fulfillment(of: [requested], timeout: 1)
        try? await Task.sleep(for: .milliseconds(60))
        board.setString("selection", forType: .string)
        let copied = await reading.value
        XCTAssertEqual(copied, .text("selection"))
        XCTAssertEqual(board.string(forType: .string), "original clipboard")

        try? await Task.sleep(for: .milliseconds(60))
        board.clearContents()
        board.setString("selection", forType: .string)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(board.string(forType: .string), "original clipboard")

        board.clearContents()
        board.setString("new user clipboard", forType: .string)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(board.string(forType: .string), "new user clipboard")

        let cleared = await AccessibilitySelection.readByCopyingSelection(pasteboard: board, copy: { board.clearContents() })
        XCTAssertEqual(cleared, .unavailable)
        XCTAssertEqual(board.string(forType: .string), "new user clipboard")
    }

    @MainActor
    func testOverlayStaysAboveReorderedFloatingSource() throws {
        try WindowTests.require()
        let source = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 600, height: 400),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let existing = Set(NSApp.windows.map { ObjectIdentifier($0) })
        let overlay = OverlayPanelController()
        let panel = try XCTUnwrap(NSApp.windows.first { $0 is TranslationPanel && !existing.contains(ObjectIdentifier($0)) })
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        defer { overlay.hide(sessionId: "stacking"); source.orderOut(nil) }
        for level in [NSWindow.Level.floating, .statusBar, .popUpMenu] {
            source.level = level
            for size in [NSSize(width: 84, height: 36), NSSize(width: 380, height: 360)] {
                overlay.show(at: NSPoint(x: 250, y: 450), size: size, sessionId: "stacking")
                source.orderFrontRegardless()
                let windows = try XCTUnwrap(NSWindow.windowNumbers(options: .allApplications))
                let overlayIndex = try XCTUnwrap(windows.firstIndex(of: NSNumber(value: panel.windowNumber)))
                let sourceIndex = try XCTUnwrap(windows.firstIndex(of: NSNumber(value: source.windowNumber)))
                XCTAssertLessThan(overlayIndex, sourceIndex, "翻译浮层被来源置顶窗口覆盖")
                XCTAssertFalse(panel.canBecomeKey)
                XCTAssertFalse(panel.canBecomeMain)
                XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, sourcePID)
            }
        }
    }

    private final class Messenger: NSObject, FlutterBinaryMessenger {
        func send(onChannel channel: String, message: Data?) {}
        func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
            callback?(FlutterStandardMethodCodec.sharedInstance().encodeSuccessEnvelope("from-main"))
        }
        func setMessageHandlerOnChannel(_ channel: String,
                                        binaryMessageHandler handler: FlutterBinaryMessageHandler?) -> FlutterBinaryMessengerConnection { 0 }
        func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
    }

    @MainActor
    func testWindowRequestsRouteLocalFirstThenToApplication() throws {
        let bridge = MacPlatformBridge.register(with: Messenger(), overlay: OverlayPanelController(),
                                                selectionMonitor: SelectionMonitor())
        var forwarded: Any?
        bridge.routeWindowRequest(FlutterMethodCall(methodName: "test/forward", arguments: nil)) {
            forwarded = $0
        }
        XCTAssertEqual(forwarded as? String, "from-main")
        var local: Any?
        bridge.routeWindowRequest(FlutterMethodCall(methodName: AppConstants.systemStatusMethod, arguments: nil)) {
            local = $0
        }
        XCTAssertNotNil((local as? [String: Any])?["accessibility"])
    }


    @MainActor
    func testCredentialsRoundTripAndSettingsRollback() throws {
        let id = "test-\(UUID().uuidString)"
        defer { try? MacPlatformBridge.storeCredentials(id: id, value: nil) }
        XCTAssertNil(try MacPlatformBridge.readCredentials(id: id))
        try MacPlatformBridge.storeCredentials(id: id, value: ["apiKey": "first"])
        XCTAssertEqual(try MacPlatformBridge.readCredentials(id: id), ["apiKey": "first"])
        try MacPlatformBridge.storeCredentials(id: id, value: ["apiKey": "second", "appId": "dummy"])
        XCTAssertEqual(try MacPlatformBridge.readCredentials(id: id), ["apiKey": "second", "appId": "dummy"])

        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        let preferences = AppPreferences.store.dictionary(forKey: AppConstants.preferencesKey)
        let settings: [String: Any] = [
            AppConstants.automaticKey: false,
            AppConstants.shortcutKey: ["key": "Escape", "modifiers": ["control", "alt"], "label": "Esc"],
            AppConstants.inputShortcutKey: ["key": "KeyR", "modifiers": ["control", "alt"], "label": "R"],
            AppConstants.screenshotShortcutKey: ["key": "KeyS", "modifiers": ["control", "alt"], "label": "S"],
            AppConstants.excludedAppsKey: [String: String](),
            AppConstants.launchAtLoginKey: [.enabled, .requiresApproval].contains(SMAppService.mainApp.status),
        ]
        for prior in [["apiKey": "original"], [:]] {
            try MacPlatformBridge.storeCredentials(id: id, value: prior)
            var response: Any?
            bridge.handle(FlutterMethodCall(methodName: AppConstants.applySettingsMethod, arguments: [
                "settings": settings, "credentials": [id: ["apiKey": "replacement"]],
            ])) { response = $0 }
            XCTAssertNotNil(response as? FlutterError)
            XCTAssertEqual(try MacPlatformBridge.readCredentials(id: id), prior)
        }
        XCTAssertEqual(AppPreferences.store.dictionary(forKey: AppConstants.preferencesKey) as NSDictionary?, preferences as NSDictionary?)
        try MacPlatformBridge.storeCredentials(id: id, value: nil)
        XCTAssertNil(try MacPlatformBridge.readCredentials(id: id))
        bridge.handle(FlutterMethodCall(methodName: AppConstants.applySettingsMethod, arguments: [
            "settings": settings, "credentials": [id: ["apiKey": "temporary"]],
        ])) { XCTAssertNotNil($0 as? FlutterError) }
        XCTAssertNil(try MacPlatformBridge.readCredentials(id: id))
    }


    @MainActor
    func testHotKeyConflictAcrossProcesses() throws {
        let child = Process()
        let output = Pipe()
        let input = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        child.arguments = ["-e", """
        import AppKit
        import Carbon
        let app = NSApplication.shared
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(9, 6912, EventHotKeyID(signature: 0x54455354, id: 1), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
        print(status)
        fflush(stdout)
        _ = readLine()
        if let reference { UnregisterEventHotKey(reference) }
        """]
        child.standardOutput = output
        child.standardInput = input
        try child.run()
        defer {
            try? input.fileHandleForWriting.write(contentsOf: Data("done\n".utf8))
            if child.isRunning { child.terminate() }
        }
        let bytes = output.fileHandleForReading.availableData
        XCTAssertEqual(String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "0")
        let monitor = SelectionMonitor()
        try monitor.configure(automatic: true, excludedApps: [], shortcuts: hotKeys(16, 11, 3))
        XCTAssertThrowsError(try monitor.configure(automatic: false, excludedApps: [], shortcuts: hotKeys(9, 11, 3)))
        XCTAssertTrue(monitor.automatic)
    }

    @MainActor
    func testScreenshotShortcutWhileEditingAndTrackingMenus() throws {
        let monitor = SelectionMonitor()
        try monitor.configure(automatic: false, excludedApps: [], shortcuts: hotKeys(7, 6, 3))
        monitor.start()
        let flags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags, repeatKey: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: 0, context: nil, characters: "F", charactersIgnoringModifiers: "f",
                isARepeat: repeatKey, keyCode: code
            ))
        }

        XCTAssertFalse(try monitor.handleScreenshotKey(key(7, flags)))
        XCTAssertFalse(try monitor.handleScreenshotKey(key(3, flags.subtracting(.shift))))
        let menu = NSMenu()
        var state = "idle"
        monitor.onScreenshotHotKey = { state = $0 === menu ? "freeze menu" : "freeze window" }
        let event = try key(3, flags.union(.capsLock))
        let synthetic = try XCTUnwrap(event.cgEvent?.copy())
        SyntheticEvent.mark(synthetic)
        XCTAssertFalse(try monitor.handleScreenshotKey(XCTUnwrap(NSEvent(cgEvent: synthetic))))
        XCTAssertEqual(state, "idle")
        XCTAssertTrue(monitor.handleScreenshotKey(event))
        XCTAssertEqual(state, "freeze window")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        XCTAssertTrue(monitor.handleScreenshotKey(event))
        XCTAssertEqual(state, "freeze menu")
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        XCTAssertTrue(try monitor.handleScreenshotKey(key(3, flags, repeatKey: true)))
        XCTAssertEqual(state, "freeze menu")
        monitor.onRecordHotKey = { _ in state = "shortcut recorded"; return true }
        XCTAssertTrue(monitor.handleScreenshotKey(event))
        XCTAssertEqual(state, "shortcut recorded")
        monitor.onRecordHotKey = nil
        XCTAssertTrue(monitor.handleScreenshotKey(event))
        XCTAssertEqual(state, "freeze window")
    }

    @MainActor
    func testHotKeyConflictPreservesPreviousConfiguration() throws {
        let first = SelectionMonitor()
        let second = SelectionMonitor()
        let probe = SelectionMonitor()
        try first.configure(automatic: false, excludedApps: [], shortcuts: hotKeys(7, 6, 3))
        try first.configure(automatic: true, excludedApps: [], shortcuts: hotKeys(7, 6, 3))
        XCTAssertTrue(first.automatic)
        try first.configure(automatic: true, excludedApps: [], shortcuts: hotKeys(3, 7, 6))
        try second.configure(automatic: true, excludedApps: [], shortcuts: hotKeys(16, 13, 4))
        XCTAssertThrowsError(try second.configure(automatic: false, excludedApps: [], shortcuts: hotKeys(7, 13, 4)))
        XCTAssertTrue(second.automatic)
        XCTAssertThrowsError(try probe.configure(automatic: false, excludedApps: [], shortcuts: hotKeys(16, 14, 5)))
        XCTAssertThrowsError(try second.configure(automatic: false, excludedApps: [], shortcuts: hotKeys(17, 17, 4)))
        XCTAssertTrue(second.automatic)
        withExtendedLifetime((first, second, probe)) {}
    }

    private func hotKeys(_ translate: UInt32, _ input: UInt32, _ screenshot: UInt32) -> [GlobalHotKey: SelectionMonitor.HotKeyBinding] {
        [
            .translate: SelectionMonitor.HotKeyBinding(keyCode: translate, modifiers: 6912),
            .input: SelectionMonitor.HotKeyBinding(keyCode: input, modifiers: 6912),
            .screenshot: SelectionMonitor.HotKeyBinding(keyCode: screenshot, modifiers: 6912),
        ]
    }

    @MainActor
    func testPasteReplacingSelectionRestoresClipboard() async throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("transnap-paste-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("原剪贴板", forType: .string)
        var pasted: String?
        let sent = await AccessibilitySelection.pasteReplacingSelection("译文", pasteboard: pasteboard) {
            pasted = pasteboard.string(forType: .string)
        }
        XCTAssertTrue(sent)
        XCTAssertEqual(pasted, "译文")
        XCTAssertEqual(pasteboard.string(forType: .string), "原剪贴板")
        _ = await AccessibilitySelection.pasteReplacingSelection("译文", pasteboard: pasteboard) {
            pasteboard.clearContents()
            pasteboard.setString("用户新复制", forType: .string)
        }
        XCTAssertEqual(pasteboard.string(forType: .string), "用户新复制")
    }

    @MainActor
    func testDictionaryAndSaveFileRejectMissingArguments() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        var codes: [String?] = []
        bridge.handle(FlutterMethodCall(methodName: AppConstants.lookupDefinitionMethod, arguments: [:])) {
            codes.append(($0 as? FlutterError)?.code)
        }
        bridge.handle(FlutterMethodCall(methodName: AppConstants.saveTextFileMethod, arguments: ["text": "a"])) {
            codes.append(($0 as? FlutterError)?.code)
        }
        XCTAssertEqual(codes, [AppConstants.badArgsError, AppConstants.badArgsError])
    }

    @MainActor
    func testScreenshotHistoryFileActionsRejectMissingOrUnreadableFiles() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        var codes: [String?] = []
        for method in [AppConstants.openFileMethod, AppConstants.revealFileMethod, AppConstants.copyImageFileMethod] {
            bridge.handle(FlutterMethodCall(methodName: method, arguments: [:])) {
                codes.append(($0 as? FlutterError)?.code)
            }
        }
        let changeCount = NSPasteboard.general.changeCount
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png").path
        bridge.handle(FlutterMethodCall(methodName: AppConstants.copyImageFileMethod, arguments: ["path": missing])) {
            codes.append(($0 as? FlutterError)?.code)
        }
        XCTAssertEqual(codes, Array(repeating: AppConstants.badArgsError, count: 3) + [AppConstants.copyFailedError])
        XCTAssertEqual(NSPasteboard.general.changeCount, changeCount)
    }

    func testSpeechVoiceUsesDefaultRegion() {
        XCTAssertEqual(SpeechService.voice(for: "en")?.language, "en-US")
        XCTAssertEqual(SpeechService.voice(for: "zh-TW")?.language, "zh-TW")
        XCTAssertEqual(SpeechService.voice(for: "ar")?.language.hasPrefix("ar"), true)
    }

    @MainActor
    func testSpeakRejectsMissingArguments() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        var response: Any?
        bridge.handle(FlutterMethodCall(methodName: AppConstants.speakMethod, arguments: ["text": "Hello"])) { response = $0 }
        XCTAssertEqual((response as? FlutterError)?.code, AppConstants.badArgsError)
    }

    @MainActor
    func testReplaceSelectionRejectsStaleSession() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        var response: Any?
        bridge.handle(FlutterMethodCall(methodName: AppConstants.replaceSelectionMethod, arguments: [
            "sessionId": "stale", "text": "译文", "focusedOnly": false,
        ])) { response = $0 }
        XCTAssertEqual(response as? String, "输入已结束，未替换原文。")
    }

    func testStickerImageDownscalesLongSide() throws {
        let wide = try StickerImage.downscaled(ImageFixtures.solid(width: 2048, height: 1024, color: .white), maxPixels: 1024)
        XCTAssertEqual([wide.width, wide.height], [1024, 512])
        let exact = try StickerImage.downscaled(ImageFixtures.solid(width: 600, height: 1024, color: .white), maxPixels: 1024)
        XCTAssertEqual([exact.width, exact.height], [600, 1024])
    }

    func testInputStatusBubbleFrameAvoidsAnchor() {
        let visible = NSRect(x: 0, y: 0, width: 400, height: 300)
        let size = NSSize(width: 120, height: 28)
        XCTAssertEqual(InputStatusBubble.frame(size: size, anchor: NSRect(x: 50, y: 100, width: 80, height: 20), area: visible),
                       NSRect(x: 50, y: 64, width: 120, height: 28))
        XCTAssertEqual(InputStatusBubble.frame(size: size, anchor: NSRect(x: 50, y: 20, width: 80, height: 20), area: visible),
                       NSRect(x: 50, y: 48, width: 120, height: 28))
        XCTAssertEqual(InputStatusBubble.frame(size: size, anchor: NSRect(x: 350, y: 100, width: 30, height: 20), area: visible),
                       NSRect(x: 280, y: 64, width: 120, height: 28))
        let short = NSRect(x: 0, y: 0, width: 400, height: 40)
        XCTAssertEqual(InputStatusBubble.frame(size: size, anchor: NSRect(x: 50, y: 10, width: 80, height: 20), area: short),
                       NSRect(x: 50, y: 0, width: 120, height: 28))
        let tiny = NSRect(x: 0, y: 0, width: 400, height: 20)
        XCTAssertEqual(InputStatusBubble.frame(size: size, anchor: NSRect(x: 50, y: 5, width: 80, height: 10), area: tiny),
                       NSRect(x: 50, y: -8, width: 120, height: 28))
    }

    func testInputStatusBubbleAvailableAreaClipsToWindow() {
        let visible = NSRect(x: 0, y: 0, width: 400, height: 300)
        let size = NSSize(width: 120, height: 28)
        let window = NSRect(x: 100, y: 50, width: 200, height: 200)
        let area = InputStatusBubble.availableArea(visible: visible, window: window)
        XCTAssertEqual(area, window)
        XCTAssertEqual(InputStatusBubble.frame(size: size, anchor: NSRect(x: 280, y: 150, width: 10, height: 20), area: area).minX, 180)
        XCTAssertEqual(InputStatusBubble.frame(size: size, anchor: NSRect(x: 20, y: 150, width: 10, height: 20), area: area).minX, 100)
        XCTAssertEqual(InputStatusBubble.availableArea(visible: visible, window: NSRect(x: 350, y: 0, width: 200, height: 100)),
                       NSRect(x: 350, y: 0, width: 50, height: 100))
        XCTAssertEqual(InputStatusBubble.availableArea(visible: visible, window: nil), visible)
        XCTAssertEqual(InputStatusBubble.availableArea(visible: visible, window: NSRect(x: 900, y: 0, width: 50, height: 50)), visible)
    }

    func testInputProgressSizeWrapsText() {
        XCTAssertEqual(InputStatusBubble.progressSize(textWidth: 39.4), NSSize(width: 78, height: 24))
    }

    @MainActor
    func testSelectionSourceSurvivesNativeEventEncoding() throws {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        var payload: [String: Any]?
        _ = bridge.onListen(withArguments: nil) { payload = $0 as? [String: Any] }
        defer { _ = bridge.onCancel(withArguments: nil) }
        let apps = [NSRunningApplication.current, try XCTUnwrap(NSWorkspace.shared.frontmostApplication)]
        for app in apps {
            let expected = try XCTUnwrap(app.localizedName)
            XCTAssertFalse(expected.isEmpty)
            bridge.emitSelectionCaptured(text: "fixture", gesture: SelectionGesture.hotkey.rawValue,
                                         x: 0, y: 0, sourcePID: app.processIdentifier, sourceAppName: expected)
            let event = try XCTUnwrap(payload)
            let codec = FlutterStandardMessageCodec.sharedInstance()
            let encoded = try XCTUnwrap(codec.encode(event))
            let decoded = try XCTUnwrap(codec.decode(encoded) as? [String: Any])
            XCTAssertEqual(decoded["sourceAppName"] as? String, expected)
            bridge.emitSelectionCaptured(text: "fixture", gesture: SelectionGesture.hotkey.rawValue,
                                         x: 0, y: 0, sourcePID: -1, sourceAppName: expected)
            XCTAssertEqual(payload?["sourceAppName"] as? String, expected)

        }
    }

    func testTestHostKeepsPreferencesAndCapturesOutOfUserData() {
        let key = "isolation-\(UUID().uuidString)"
        defer { AppPreferences.store.removeObject(forKey: key) }
        AppPreferences.store.set(true, forKey: key)
        XCTAssertTrue(AppPreferences.store.bool(forKey: key))
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        let directory = AppPreferences.store.string(forKey: AppConstants.screenshotSaveDirectoryKey)
        XCTAssertEqual(directory?.hasPrefix(FileManager.default.temporaryDirectory.path), true)
    }

    func testAppearanceSnapshotCarriesOpaqueAccentColors() {
        let original = AppPreferences.store.dictionary(forKey: AppConstants.preferencesKey)
        defer {
            if let original {
                AppPreferences.store.set(original, forKey: AppConstants.preferencesKey)
            } else {
                AppPreferences.store.removeObject(forKey: AppConstants.preferencesKey)
            }
        }
        AppPreferences.store.removeObject(forKey: AppConstants.preferencesKey)
        let snapshot = NativeGlassFactory.appearanceSnapshot()
        XCTAssertEqual(snapshot[AppConstants.highContrastKey] as? Bool, NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        XCTAssertEqual(snapshot[AppConstants.prefersOpaqueGlassKey] as? Bool, NativeGlassFactory.prefersOpaqueGlass)
        for key in [AppConstants.accentLightKey, AppConstants.accentDarkKey] {
            let argb = snapshot[key] as? Int
            XCTAssertNotNil(argb)
            XCTAssertEqual((argb ?? 0) >> 24 & 0xFF, 0xFF)
        }
        AppPreferences.store.set([AppConstants.accentColorKey: "purple"], forKey: AppConstants.preferencesKey)
        let custom = NativeGlassFactory.appearanceSnapshot()
        XCTAssertEqual(custom[AppConstants.accentLightKey] as? Int, 0xFF6E_56CF)
        XCTAssertEqual(custom[AppConstants.accentDarkKey] as? Int, 0xFF9B_8AFB)
    }

    @MainActor
    func testDeviceLanguageDetection() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        bridge.handle(FlutterMethodCall(methodName: AppConstants.languageCandidatesMethod, arguments: [
            "text": "Bonjour, cette application permet de traduire le texte sélectionné dans une autre langue sans interrompre votre travail.",
            "hints": ["en": 20.0, "fr": 3.0],
        ])) { value in
            let candidates = (value as? [String: Any])?["candidates"] as? [[String: Any]]
            XCTAssertEqual(candidates?.first?["code"] as? String, "fr")
        }
    }

    func testSystemTranslationErrorCodes() {
        XCTAssertEqual(SystemTranslationService.errorCode(for: TranslationError.notInstalled),
                       AppConstants.translationNotInstalledError)
        for unsupported in [TranslationError.unsupportedSourceLanguage,
                            TranslationError.unsupportedTargetLanguage,
                            TranslationError.unsupportedLanguagePairing] {
            XCTAssertEqual(SystemTranslationService.errorCode(for: unsupported),
                           AppConstants.translationUnsupportedError)
        }
        XCTAssertEqual(SystemTranslationService.errorCode(for: TranslationError.internalError),
                       AppConstants.translateFailedError)
        XCTAssertEqual(SystemTranslationService.errorCode(for: SystemTranslationService.IncompleteResponse()),
                       AppConstants.translateFailedError)
    }

    @MainActor
    func testSystemTranslationRejectsMalformedArguments() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        var codes: [String?] = []
        bridge.handle(FlutterMethodCall(methodName: AppConstants.systemTranslateMethod, arguments: [
            "requestId": "r1", "source": "en", "target": "zh-CN", "strategy": AppConstants.systemTranslationHighFidelity,
        ])) { codes.append(($0 as? FlutterError)?.code) }
        bridge.handle(FlutterMethodCall(methodName: AppConstants.systemTranslationStatusMethod, arguments: [
            "pairs": [["en"]],
        ])) { codes.append(($0 as? FlutterError)?.code) }
        bridge.handle(FlutterMethodCall(methodName: AppConstants.cancelSystemTranslationMethod, arguments: [:])) {
            codes.append(($0 as? FlutterError)?.code)
        }
        XCTAssertEqual(codes, Array(repeating: AppConstants.badArgsError, count: 3))
    }
    @MainActor
    func testOverlayPanelDoesNotBecomeKeyOrMain() {
        let panel = TranslationPanel(
            contentRect: NSRect(x: 0, y: 0, width: 84, height: 36),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    }

    func testOverlayContentResizeUsesCubicEaseOutAndKeepsTopLeft() {
        let small = NSRect(x: 50, y: 452, width: 720, height: 148)
        let large = NSRect(x: 50, y: 180, width: 720, height: 420)
        for (from, to) in [(small, large), (large, small)] {
            let morph = OverlayMorph(from: from, to: to)
            XCTAssertEqual(morph.duration, 0.16)
            let middle = morph.frame(elapsed: 0.08)
            XCTAssertEqual(middle.height, from.height + (to.height - from.height) * 0.875)
            XCTAssertEqual(middle.maxY, 600)
            XCTAssertEqual(middle.minX, 50)
            XCTAssertEqual(morph.frame(elapsed: 0.16), to)
        }
    }

    func testOverlayMorphKeepsTopLeftOvershootsOnlyWhenExpandingAndEndsExactly() {
        let trigger = NSRect(x: 100, y: 572, width: 72, height: 28)
        let card = NSRect(x: 100, y: 180, width: 720, height: 420)
        let expand = OverlayMorph(from: trigger, to: card)
        let collapse = OverlayMorph(from: card, to: trigger)
        let expanding = stride(from: 0, to: expand.duration, by: 0.005).map(expand.frame)
        let collapsing = stride(from: 0, to: collapse.duration, by: 0.005).map(collapse.frame)
        for frame in expanding + collapsing {
            XCTAssertEqual(frame.minX, 100, accuracy: 0.001)
            XCTAssertEqual(frame.maxY, 600, accuracy: 0.001)
        }
        let widest = expanding.map(\.width).max() ?? 0
        XCTAssertGreaterThan(widest, 720)
        XCTAssertLessThan(widest, 720 + 648 * 0.03)
        XCTAssertEqual(collapsing.map(\.height), collapsing.map(\.height).sorted(by: >))
        XCTAssertGreaterThanOrEqual(collapsing.last?.height ?? 0, 28)
        XCTAssertEqual(expand.frame(elapsed: expand.duration), card)
        XCTAssertEqual(collapse.frame(elapsed: collapse.duration), trigger)
    }

    @MainActor
    func testControlTargetFollowsTheWindowThatReceivesTheClick() async throws {
        try WindowTests.require()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let frame = NSRect(x: screen.frame.midX - 4, y: screen.frame.midY - 4, width: 8, height: 8)
        let point = CGPoint(x: screen.frame.midX, y: screen.frame.maxY - screen.frame.midY)
        let own = ProcessInfo.processInfo.processIdentifier
        for (passesThrough, transparent) in [(false, false), (true, false), (false, true)] {
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.backgroundColor = transparent ? .clear : NSColor(white: 0.5, alpha: 0.3)
            if passesThrough { panel.ignoresMouseEvents = true }
            panel.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(300))
            let target = MCPControl.visibleWindow(at: point)?.pid
            if passesThrough || transparent {
                XCTAssertNotEqual(target, own)
            } else {
                XCTAssertEqual(target, own)
            }
            panel.close()
        }
    }

    @MainActor
    func testOverlayContentSizePositionAndStaleCommands() throws {
        try WindowTests.require()
        let screen = try XCTUnwrap(NSScreen.main)
        let anchor = NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY + 100)
        let overlay = OverlayPanelController()
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        overlay.show(at: anchor, size: NSSize(width: 84, height: 36), sessionId: "s1")
        XCTAssertEqual(overlay.frame.size, NSSize(width: 84, height: 36))
        XCTAssertTrue(overlay.isPanelVisible)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, sourcePID)

        overlay.setCaptureHidden(true)
        overlay.show(at: anchor, size: NSSize(width: 84, height: 36), sessionId: "s1")
        XCTAssertFalse(overlay.isPanelVisible)
        overlay.setCaptureHidden(false)
        XCTAssertTrue(overlay.isPanelVisible)
        let top = overlay.frame.maxY
        overlay.resize(sessionId: "s1", size: NSSize(width: 320, height: 220))
        XCTAssertEqual(overlay.frame.maxY, top)
        let resultFrame = overlay.frame
        overlay.resize(sessionId: "old", size: NSSize(width: 900, height: 900))
        overlay.hide(sessionId: "old")
        XCTAssertEqual(overlay.frame, resultFrame)
        XCTAssertTrue(overlay.isPanelVisible)
        overlay.hide(sessionId: "s1")
        XCTAssertFalse(overlay.isPanelVisible)
        overlay.setCaptureHidden(true)
        overlay.show(at: anchor, size: resultFrame.size, sessionId: "recognition", duringCapture: true)
        overlay.setCaptureHidden(true)
        XCTAssertTrue(overlay.isPanelVisible)
        overlay.hide(sessionId: "recognition")
        overlay.setCaptureHidden(false)
        XCTAssertFalse(overlay.isPanelVisible)
    }

    @MainActor
    func testPassiveInvalidationOnlyClosesTriggerAndEscapeClosesResult() throws {
        try WindowTests.require()
        for retained in [false, true] {
            let overlay = OverlayPanelController()
            let bridge = MacPlatformBridge(overlay: overlay, selectionMonitor: SelectionMonitor())
            var events: [[String: Any]] = []
            _ = bridge.onListen(withArguments: nil) { events.append($0 as! [String: Any]) }
            bridge.emitSelectionCaptured(text: "Hello", gesture: SelectionGesture.drag.rawValue, x: 300, y: 500, sourcePID: 100, sourceAppName: "Fixture")
            let sessionId = events.last!["sessionId"] as! String
            let show = FlutterMethodCall(methodName: AppConstants.showOverlayMethod, arguments: [
                "sessionId": sessionId, "x": 300.0, "y": 500.0, "width": 720.0, "height": 420.0,
            ])
            bridge.handle(show) { _ in }
            if retained {
                bridge.handle(FlutterMethodCall(methodName: AppConstants.retainOverlayMethod, arguments: ["sessionId": sessionId])) { _ in }
            }
            let frame = overlay.frame
            bridge.sourceApplicationChanged(to: 200)
            bridge.invalidateSelection()
            if retained {
                bridge.emitSelectionCaptured(text: "Ignored", gesture: SelectionGesture.selectAll.rawValue, x: 500, y: 600, sourcePID: 200, sourceAppName: "Other Fixture")
                XCTAssertTrue(overlay.isPanelVisible)
                XCTAssertEqual(overlay.frame, frame)
                XCTAssertTrue(bridge.hasSelection)
                XCTAssertTrue(bridge.retainsResult)
                XCTAssertTrue(bridge.closeVisibleCard())
            }
            XCTAssertFalse(overlay.isPanelVisible)
            XCTAssertFalse(bridge.hasSelection)
            XCTAssertFalse(bridge.retainsResult)
            XCTAssertEqual(events.last?["sessionId"] as? String, sessionId)
            bridge.handle(show) { _ in }
            XCTAssertFalse(overlay.isPanelVisible)
        }
    }

    @MainActor
    func testReplacementAndEscapeKeepSessionIdentity() throws {
        try WindowTests.require()
        let overlay = OverlayPanelController()
        let bridge = MacPlatformBridge(overlay: overlay, selectionMonitor: SelectionMonitor())
        var events: [[String: Any]] = []
        _ = bridge.onListen(withArguments: nil) { events.append($0 as! [String: Any]) }
        bridge.emitSelectionCaptured(text: "first", gesture: SelectionGesture.drag.rawValue, x: 300, y: 500, sourcePID: 100, sourceAppName: "Fixture")
        let oldId = events.last!["sessionId"] as! String
        bridge.handle(FlutterMethodCall(methodName: AppConstants.retainOverlayMethod, arguments: ["sessionId": oldId])) { _ in }
        bridge.emitSelectionCaptured(text: "second", gesture: SelectionGesture.hotkey.rawValue, x: 300, y: 500, sourcePID: 100, sourceAppName: "Fixture")
        let newId = events.last!["sessionId"] as! String
        bridge.handle(FlutterMethodCall(methodName: AppConstants.showOverlayMethod, arguments: [
            "sessionId": newId, "x": 300.0, "y": 500.0, "width": 84.0, "height": 36.0,
        ])) { _ in }
        bridge.handle(FlutterMethodCall(methodName: AppConstants.hideOverlayMethod, arguments: ["sessionId": oldId])) { _ in }
        XCTAssertTrue(overlay.isPanelVisible)
        bridge.invalidateSelection(eventType: AppConstants.escapePressedMethod)
        XCTAssertFalse(overlay.isPanelVisible)
        XCTAssertEqual(events.last?["type"] as? String, AppConstants.escapePressedMethod)
        XCTAssertEqual(events.last?["sessionId"] as? String, newId)
    }

    func testKeyboardSelectionGestures() {
        XCTAssertEqual(SelectionGesture.keyName(keyCode: 0, modifiers: .command), AppConstants.selectAllKeyName)
        XCTAssertEqual(SelectionGesture.keyName(keyCode: 0, modifiers: [.command, .shift]), "KeyA")
        XCTAssertEqual(SelectionGesture.keyName(keyCode: 0, modifiers: [.command, .capsLock]), AppConstants.selectAllKeyName)
        XCTAssertEqual(SelectionGesture.keyName(keyCode: 123, modifiers: .shift), "ArrowLeft")
        XCTAssertEqual(SelectionGesture.keyName(keyCode: 115, modifiers: [.shift, .command]), "Home")
        XCTAssertNil(SelectionGesture.keyName(keyCode: 255, modifiers: .shift))
    }

    func testTextSelectionContextKinds() {
        XCTAssertEqual(TextSelectionContext.kind(ofRole: "AXWebArea"), .web)
        XCTAssertEqual(TextSelectionContext.kind(ofRole: "AXTextArea"), .text)
        XCTAssertEqual(TextSelectionContext.kind(ofRole: "AXCell"), .nonText)
        XCTAssertEqual(TextSelectionContext.kind(ofRole: "AXStaticText"), .other)
        for roles in [["AXStaticText", "AXRow", "AXOutline"], ["AXCell", "AXTable"], ["AXBrowser"], ["AXButton", "AXWebArea"]] {
            XCTAssertFalse(TextSelectionContext.shouldReadSelectedText(context: roles.map(TextSelectionContext.kind(ofRole:))))
        }
        for roles in [["AXTextArea"], ["AXStaticText", "AXWebArea"], ["AXStaticText", "AXList"], [], ["AXWebArea", "AXCell"]] {
            XCTAssertTrue(TextSelectionContext.shouldReadSelectedText(context: roles.map(TextSelectionContext.kind(ofRole:))))
        }
    }

    @MainActor
    func testScreenCaptureOcrReadsDrawnText() async throws {
        let ready = await ScreenCaptureService.prewarmTextRecognition()
        XCTAssertTrue(ready)
        let image = NSImage(size: NSSize(width: 200, height: 60))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 200, height: 60))
        let text = "HelloOCR" as NSString
        text.draw(at: NSPoint(x: 8, y: 18), withAttributes: [
            .font: NSFont.systemFont(ofSize: 28),
            .foregroundColor: NSColor.black,
        ])
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let recognized = try await ScreenCaptureService.recognizeText(image: ScreenCaptureService.decodeImage(png: png))
        XCTAssertTrue(recognized.contains("HelloOCR"), recognized)
        let blocks = try await ScreenCaptureService.recognizeBlocks(png: png)
        XCTAssertFalse(blocks.isEmpty)
        XCTAssertTrue(blocks[0].text.contains("HelloOCR"), String(describing: blocks))
        let channel = blocks[0].channelValue
        XCTAssertEqual(channel["text"] as? String, blocks[0].text)
        XCTAssertGreaterThan(try XCTUnwrap(channel["width"] as? Double), 0)
        XCTAssertGreaterThan(try XCTUnwrap(channel["height"] as? Double), 0)
        let blank = NSImage(size: NSSize(width: 8, height: 8))
        blank.lockFocus()
        NSColor.white.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 8, height: 8))
        blank.unlockFocus()
        let blankTiff = try XCTUnwrap(blank.tiffRepresentation)
        let blankBitmap = try XCTUnwrap(NSBitmapImageRep(data: blankTiff))
        let blankPng = try XCTUnwrap(blankBitmap.representation(using: .png, properties: [:]))
        let empty = try await ScreenCaptureService.recognizeText(image: ScreenCaptureService.decodeImage(png: blankPng))
        XCTAssertTrue(empty.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testOcrSegmentsSplitAtSpacesAndCharacterClasses() {
        let text = "我去bank，don't 用"
        let pieces = ScreenCaptureService.segmentRanges(text).map { String(text[$0]) }
        XCTAssertEqual(pieces, ["我去", "bank", "，", "don", "'", "t", "用"])
    }

    func testScreenCaptureOcrLocatesEmbeddedWordSegment() async throws {
        let image = NSImage(size: NSSize(width: 600, height: 80))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 600, height: 80))
        ("我们用 cache 机制" as NSString).draw(at: NSPoint(x: 12, y: 22), withAttributes: [
            .font: NSFont.systemFont(ofSize: 32),
            .foregroundColor: NSColor.black,
        ])
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        let blocks = try await ScreenCaptureService.recognizeBlocks(png: png)
        let block = try XCTUnwrap(blocks.first)
        let start = try XCTUnwrap(block.text.range(of: "cache"))
        let offset = block.text.utf16.distance(from: block.text.startIndex, to: start.lowerBound)
        let word = try XCTUnwrap(block.segments.first { $0.start == offset }, String(describing: block.segments))
        XCTAssertEqual(word.end, offset + 5)
        XCTAssertTrue(block.rect.insetBy(dx: -1, dy: -1).contains(word.rect), "\(word.rect) \(block.rect)")
        XCTAssertLessThan(word.rect.width, block.rect.width / 2)
        let channel = try XCTUnwrap(block.channelValue["segments"] as? [[String: Any]])
        XCTAssertEqual(channel.count, block.segments.count)
        XCTAssertNotNil(channel.first?["width"] as? Double)
    }

    private func generatedCode(_ name: String, message: String, scale: CGFloat) throws -> CGImage {
        let filter = try XCTUnwrap(CIFilter(name: name))
        filter.setValue(Data(message.utf8), forKey: "inputMessage")
        let output = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return try XCTUnwrap(CIContext().createCGImage(output, from: output.extent))
    }

    @MainActor
    func testDetectCodesReadsQRAndBarcodeInPositionOrder() async throws {
        let link = "https://example.com/a?b=1"
        let qr = try generatedCode("CIQRCodeGenerator", message: link, scale: 6)
        let bar = try generatedCode("CICode128BarcodeGenerator", message: "TRANSLATE-108", scale: 2)
        let context = try ImageFixtures.bitmapContext(width: 640, height: 520)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 520))
        context.interpolationQuality = .none
        for x in [40, 360] {
            context.draw(qr, in: CGRect(x: x, y: 260, width: qr.width, height: qr.height))
        }
        context.draw(bar, in: CGRect(x: 40, y: 40, width: bar.width, height: bar.height))
        let image = try XCTUnwrap(context.makeImage())
        let png = try PNGEncoding.data(image)
        let codes = try await ScreenCaptureService.detectCodes(image: ScreenCaptureService.decodeImage(png: png))
        XCTAssertEqual(codes, [
            ["symbology": "qr", "payload": link],
            ["symbology": "code128", "payload": "TRANSLATE-108"],
        ])
        let blank = try ImageFixtures.png(width: 64, height: 64, color: .white)
        let none = try await ScreenCaptureService.detectCodes(image: ScreenCaptureService.decodeImage(png: blank))
        XCTAssertEqual(none, [])
    }

    func testShortcutRejectsTextEditingCombinations() {
        let command: UInt32 = 256, shift: UInt32 = 512, option: UInt32 = 2048
        let editingMessage = "这个组合是全选、撤销、剪切、复制或粘贴快捷键，请换一个组合。"
        XCTAssertThrowsError(try SelectionMonitor.validateShortcut(keyCode: 8, modifiers: command)) {
            XCTAssertEqual($0.localizedDescription, editingMessage)
        }
        XCTAssertThrowsError(try SelectionMonitor.validateShortcut(keyCode: 9, modifiers: command | shift)) {
            XCTAssertEqual($0.localizedDescription, editingMessage)
        }
        do {
            try SelectionMonitor.validateShortcut(keyCode: 8, modifiers: command | option)
        } catch {
            XCTAssertNotEqual(error.localizedDescription, editingMessage)
        }
    }

    func testShortcutBindingMapsKeyNamesAndCarbonModifiers() {
        XCTAssertEqual(ShortcutNames.binding(["key": "KeyT", "modifiers": ["control", "alt"]]),
                       SelectionMonitor.HotKeyBinding(keyCode: 17, modifiers: UInt32(controlKey | optionKey)))
        XCTAssertEqual(ShortcutNames.binding(["key": "Digit1", "modifiers": ["shift", "meta"]]),
                       SelectionMonitor.HotKeyBinding(keyCode: 18, modifiers: UInt32(shiftKey | cmdKey)))
    }

    func testDefaultShortcutsFillOnlyMissingPreferences() {
        let stored: [String: Any] = [
            AppConstants.inputShortcutKey: ["key": "Digit1", "modifiers": ["meta"], "label": "1"],
        ]
        let filled = AppPreferences.withDefaultShortcuts(stored)
        XCTAssertEqual(filled[AppConstants.shortcutKey] as? NSDictionary,
                       ["key": "KeyT", "modifiers": ["control", "alt"], "label": "T"] as NSDictionary)
        XCTAssertEqual(filled[AppConstants.inputShortcutKey] as? NSDictionary,
                       ["key": "Digit1", "modifiers": ["meta"], "label": "1"] as NSDictionary)
        XCTAssertEqual(filled[AppConstants.screenshotShortcutKey] as? NSDictionary,
                       ["key": "KeyS", "modifiers": ["control", "alt"], "label": "S"] as NSDictionary)
    }

    func testLanguageCandidatesFollowHintsAndReportUnchangedChineseScripts() {
        let hints = ["en": 20.0, "zh-Hans": 30.0, "ro": 1.0, "it": 3.0, "ja": 3.0]
        let english = LanguageDetection.candidates("Animation duration", hints: hints)
        let ranked = english["candidates"] as! [[String: Any]]
        XCTAssertEqual(ranked.first?["code"] as? String, "en")
        let confidences = ranked.compactMap { $0["confidence"] as? Double }
        XCTAssertEqual(confidences, confidences.sorted(by: >))
        XCTAssertEqual(english["unchangedScripts"] as? [String], [])
        let japanese = LanguageDetection.candidates("設定を開く", hints: hints)
        XCTAssertEqual((japanese["candidates"] as! [[String: Any]]).first?["code"] as? String, "ja")
        XCTAssertEqual(LanguageDetection.candidates("这是简体中文", hints: hints)["unchangedScripts"] as? [String], ["Hans"])
        XCTAssertEqual(LanguageDetection.candidates("這是繁體中文", hints: hints)["unchangedScripts"] as? [String], ["Hant"])
    }

    func testWebLinkAcceptsOnlyHttpLinksWithHost() {
        XCTAssertEqual(WebLink.url(from: "https://example.com/a")?.absoluteString, "https://example.com/a")
        XCTAssertNotNil(WebLink.url(from: "HTTP://EXAMPLE.COM"))
        for raw in ["https://", "example.com", "file:///etc/hosts", "javascript:alert(1)", "tel:10086", ""] {
            XCTAssertNil(WebLink.url(from: raw), raw)
        }
    }

    @MainActor
    private func composerFixture(_ directory: URL, _ name: String, width: Int, height: Int, color: NSColor) throws -> String {
        let url = directory.appendingPathComponent(name)
        try ImageFixtures.png(width: width, height: height, color: color).write(to: url)
        return url.path
    }

    private func composedPixel(_ png: Data, _ x: Int, _ y: Int) throws -> [Int] {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        var samples = [Int](repeating: 0, count: rep.samplesPerPixel)
        rep.getPixel(&samples, atX: x, y: y)
        return samples
    }

    @MainActor
    func testScreenshotComposerStitchSplitAndCompare() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
        let wide = try composerFixture(directory, "wide.png", width: 40, height: 20, color: red)
        let small = try composerFixture(directory, "small.png", width: 20, height: 10, color: blue)

        let vertical = try ScreenshotComposer.stitch(paths: [wide, small], vertical: true)
        let verticalRep = try XCTUnwrap(NSBitmapImageRep(data: vertical))
        XCTAssertEqual([verticalRep.pixelsWide, verticalRep.pixelsHigh], [40, 30])
        XCTAssertEqual(try composedPixel(vertical, 39, 19), [255, 0, 0, 255])
        XCTAssertEqual(try composedPixel(vertical, 10, 20), [0, 0, 255, 255])
        XCTAssertEqual(try composedPixel(vertical, 29, 29), [0, 0, 255, 255])
        XCTAssertEqual(try composedPixel(vertical, 9, 25)[3], 0)
        XCTAssertEqual(try composedPixel(vertical, 30, 25)[3], 0)
        let horizontal = try ScreenshotComposer.stitch(paths: [wide, small], vertical: false)
        let horizontalRep = try XCTUnwrap(NSBitmapImageRep(data: horizontal))
        XCTAssertEqual([horizontalRep.pixelsWide, horizontalRep.pixelsHigh], [60, 20])
        XCTAssertEqual(try composedPixel(horizontal, 40, 5), [0, 0, 255, 255])
        XCTAssertEqual(try composedPixel(horizontal, 59, 14), [0, 0, 255, 255])
        XCTAssertEqual(try composedPixel(horizontal, 45, 4)[3], 0)
        XCTAssertEqual(try composedPixel(horizontal, 45, 15)[3], 0)

        let tall = try composerFixture(directory, "tall-top.png", width: 20, height: 20, color: red)
        let tallBottom = try composerFixture(directory, "tall-bottom.png", width: 20, height: 30, color: blue)
        let column = directory.appendingPathComponent("column.png")
        try ScreenshotComposer.stitch(paths: [tall, tallBottom], vertical: true).write(to: column)
        let pieces = try ScreenshotComposer.split(path: column.path, parts: 3)
        XCTAssertEqual(try pieces.map { try XCTUnwrap(NSBitmapImageRep(data: $0)).pixelsHigh }, [16, 16, 18])
        XCTAssertEqual(try composedPixel(pieces[1], 0, 3), [255, 0, 0, 255])
        XCTAssertEqual(try composedPixel(pieces[1], 0, 4), [0, 0, 255, 255])
        XCTAssertEqual(try composedPixel(pieces[2], 19, 17), [0, 0, 255, 255])
        let line = try composerFixture(directory, "line.png", width: 4, height: 1, color: red)
        XCTAssertThrowsError(try ScreenshotComposer.split(path: line, parts: 2))
        XCTAssertThrowsError(try ScreenshotComposer.split(path: column.path, parts: 11))
        XCTAssertThrowsError(try ScreenshotComposer.stitch(paths: [wide, directory.appendingPathComponent("missing.png").path], vertical: true))

        let same = try ScreenshotComposer.compare(first: wide, second: wide)
        XCTAssertEqual([same.different, same.total], [0, 800])
        let taller = try composerFixture(directory, "taller.png", width: 40, height: 30, color: red)
        let grown = try ScreenshotComposer.compare(first: wide, second: taller)
        XCTAssertEqual([grown.different, grown.total], [400, 1200])
        XCTAssertEqual(try composedPixel(grown.mask, 0, 0)[3], 0)
        XCTAssertEqual(try composedPixel(grown.mask, 0, 25)[3], 153)
        let recolored = try composerFixture(directory, "blue.png", width: 40, height: 20, color: blue)
        XCTAssertEqual(try ScreenshotComposer.compare(first: wide, second: recolored).different, 800)
    }

    @MainActor
    func testRequestAccessReusesExistingGrant() async throws {
        guard ScreenCaptureService.isAuthorized() else {
            throw XCTSkip("测试进程没有屏幕录制授权，无法断言复用路径。")
        }
        let granted = await ScreenCaptureService.requestAccess()
        XCTAssertTrue(granted)
    }

    @MainActor
    func testScreenshotSnapshotReportsScreenAccessWithoutCaptureBytes() throws {
        let controller = ScreenshotWindowController()
        defer { controller.shutdown() }
        let snapshotExpectation = expectation(description: AppConstants.getScreenshotMethod)
        var snapshot: [String: Any]?
        controller.handle(FlutterMethodCall(methodName: AppConstants.getScreenshotMethod, arguments: nil)) { value in
            snapshot = value as? [String: Any]
            snapshotExpectation.fulfill()
        }
        wait(for: [snapshotExpectation], timeout: 1)
        let body = try XCTUnwrap(snapshot)
        XCTAssertNotNil(body["screenAccess"] as? Bool)
        XCTAssertNil(body["pixels"])
        XCTAssertNil(body[AppConstants.screenshotPixelTokenKey])
        XCTAssertNil(body["id"])
    }

    @MainActor
    func testScreenshotPixelLifetimeAcrossReplacementCancellationAndShutdown() throws {
        let controller = ScreenshotWindowController()
        defer { controller.shutdown() }
        func publish(_ image: CGImage, id: String) throws -> Int64 {
            controller.seedCaptureForTesting(image: image, id: id, width: CGFloat(image.width), height: CGFloat(image.height))
            var snapshot: [String: Any]?
            controller.handle(FlutterMethodCall(methodName: AppConstants.getScreenshotMethod, arguments: nil)) {
                snapshot = $0 as? [String: Any]
            }
            let frame = try XCTUnwrap(snapshot)
            XCTAssertNil(frame["pixels"])
            XCTAssertEqual(frame["id"] as? String, id)
            XCTAssertEqual(frame["rowBytes"] as? Int, image.bytesPerRow)
            return try XCTUnwrap(frame[AppConstants.screenshotPixelTokenKey] as? Int64)
        }
        let red = try ImageFixtures.solid(width: 3, height: 2, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
        let blue = try ImageFixtures.solid(width: 7, height: 3, color: .blue)
        let first = try publish(red, id: "first")
        let reading = try XCTUnwrap(copyScreenshotPixels(first)?.takeRetainedValue())
        let second = try publish(blue, id: "second")
        XCTAssertNil(copyScreenshotPixels(first)?.takeRetainedValue())
        let current = try XCTUnwrap(copyScreenshotPixels(second)?.takeRetainedValue())
        controller.cancelCapture()
        XCTAssertNil(copyScreenshotPixels(second)?.takeRetainedValue())
        XCTAssertEqual(reading as Data, red.dataProvider?.data as Data?)
        XCTAssertEqual(current as Data, blue.dataProvider?.data as Data?)
        let last = try publish(red, id: "last")
        controller.shutdown()
        XCTAssertNil(copyScreenshotPixels(last)?.takeRetainedValue())
    }

    @MainActor
    private func exportScreenshot(_ controller: ScreenshotWindowController, method: String, arguments: [String: Any],
                                  whilePending: () -> Void = {}) async -> Any? {
        let completed = expectation(description: method)
        var response: Any?
        controller.handle(FlutterMethodCall(methodName: method, arguments: arguments)) { value in
            response = value
            completed.fulfill()
        }
        whilePending()
        await fulfillment(of: [completed], timeout: 3)
        return response
    }

    @MainActor
    func testScreenshotCopyPreservesOpaqueAndPremultipliedShadowPixelsIncludingOneByOneWithoutDPI() async throws {
        let board = NSPasteboard.withUniqueName()
        let controller = ScreenshotWindowController(pasteboard: board)
        defer { controller.shutdown(); board.releaseGlobally() }
        controller.seedCaptureForTesting(image: try ImageFixtures.solid(width: 4, height: 4, color: .white), id: "shot")
        let frames: [(Int, Int, [UInt8])] = [
            (1, 1, [17, 82, 201, 255]),
            (3, 2, [
                255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255,
                13, 41, 93, 128, 0, 0, 0, 54, 0, 0, 0, 0,
            ]),
        ]
        for (width, height, bytes) in frames {
            let response = await exportScreenshot(controller, method: AppConstants.copyScreenshotMethod, arguments: [
                "id": "shot", AppConstants.screenshotRGBAKey: FlutterStandardTypedData(bytes: Data(bytes)),
                AppConstants.screenshotWidthKey: width, AppConstants.screenshotHeightKey: height,
            ])
            XCTAssertNil(response)
            let png = try XCTUnwrap(board.data(forType: .png))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertNil(properties[kCGImagePropertyDPIWidth])
            XCTAssertNil(properties[kCGImagePropertyDPIHeight])
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, width)
            XCTAssertEqual(image.height, height)
            XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
            let context = try ImageFixtures.bitmapContext(width: width, height: height)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = try XCTUnwrap(context.data)
            for y in 0..<height {
                let row = UnsafeRawBufferPointer(start: pixels.advanced(by: y * context.bytesPerRow), count: width * 4)
                XCTAssertEqual(Array(row), Array(bytes[(y * width * 4)..<((y + 1) * width * 4)]))
            }
        }
    }

    @MainActor
    func testScreenshotExportRejectsShortLongEmptyAndOverflowingRGBAWithoutChangingClipboardOrEditor() async throws {
        let board = NSPasteboard.withUniqueName()
        let controller = ScreenshotWindowController(pasteboard: board)
        defer { controller.shutdown(); board.releaseGlobally() }
        controller.seedCaptureForTesting(image: try ImageFixtures.solid(width: 1, height: 1, color: .blue), id: "shot")
        XCTAssertTrue(board.setString("original", forType: .string))
        let revision = board.changeCount
        for (width, height, count) in [(1, 1, 3), (1, 1, 5), (0, 1, 0), (1, -1, 4), (Int.max, 2, 4)] {
            let response = await exportScreenshot(controller, method: AppConstants.copyScreenshotMethod, arguments: [
                "id": "shot", AppConstants.screenshotRGBAKey: FlutterStandardTypedData(bytes: Data(repeating: 255, count: count)),
                AppConstants.screenshotWidthKey: width, AppConstants.screenshotHeightKey: height,
            ])
            XCTAssertEqual((response as? FlutterError)?.code, AppConstants.badArgsError)
        }
        XCTAssertTrue(controller.isCurrentCapture("shot"))
        XCTAssertEqual(board.changeCount, revision)
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    @MainActor
    func testScreenshotExportReplacementCancellationAndCloseLeaveClipboardFilesAndPinsUnchangedUntilValidSave() async throws {
        let board = NSPasteboard.withUniqueName()
        let controller = ScreenshotWindowController(pasteboard: board)
        let defaults = AppPreferences.store
        let key = AppConstants.screenshotSaveDirectoryKey
        let previous = defaults.object(forKey: key)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            controller.shutdown()
            board.releaseGlobally()
            defaults.set(previous, forKey: key)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults.set(root.path, forKey: key)
        XCTAssertTrue(board.setString("original", forType: .string))
        let revision = board.changeCount
        let image = try ImageFixtures.solid(width: 2, height: 2, color: .blue)
        var arguments: [String: Any] = [
            "id": "shot", "name": "截图.png", "copy": true, "x": 0.0, "y": 0.0,
            AppConstants.screenshotRGBAKey: FlutterStandardTypedData(bytes: Data([23, 45, 67, 255])),
            AppConstants.screenshotWidthKey: 1, AppConstants.screenshotHeightKey: 1,
        ]
        for method in [AppConstants.saveScreenshotMethod, AppConstants.copyScreenshotMethod, AppConstants.pinScreenshotMethod] {
            controller.seedCaptureForTesting(image: image, id: "shot")
            let response = await exportScreenshot(controller, method: method, arguments: arguments) {
                switch method {
                case AppConstants.saveScreenshotMethod: controller.seedCaptureForTesting(image: image, id: "replacement")
                case AppConstants.copyScreenshotMethod: controller.cancelCapture()
                default: controller.closeForCapture()
                }
            }
            XCTAssertEqual((response as? FlutterError)?.code, AppConstants.staleCaptureError)
            XCTAssertEqual(board.changeCount, revision)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
            XCTAssertEqual(controller.pins.count, 0)
        }
        controller.seedCaptureForTesting(image: image, id: "shot")
        arguments["name"] = "../invalid.png"
        let failed = await exportScreenshot(controller, method: AppConstants.saveScreenshotMethod, arguments: arguments)
        XCTAssertEqual((failed as? FlutterError)?.code, AppConstants.saveFailedError)
        XCTAssertTrue(controller.isCurrentCapture("shot"))
        XCTAssertEqual(board.changeCount, revision)
        arguments["name"] = "截图.png"
        let saved = await exportScreenshot(controller, method: AppConstants.saveScreenshotMethod, arguments: arguments)
        let file = URL(fileURLWithPath: try XCTUnwrap(saved as? String))
        XCTAssertTrue(file.path.hasPrefix(root.path + "/"))
        XCTAssertEqual(try Data(contentsOf: file), try XCTUnwrap(board.data(forType: .png)))
    }

    @MainActor
    func testSaveAndCopyKeepsTheSavedFileWhenTheClipboardRejectsTheImage() async throws {
        let board = RejectingPasteboard.withUniqueName()
        object_setClass(board, RejectingPasteboard.self)
        let controller = ScreenshotWindowController(pasteboard: board)
        let defaults = AppPreferences.store
        let key = AppConstants.screenshotSaveDirectoryKey
        let previous = defaults.object(forKey: key)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            controller.shutdown()
            board.releaseGlobally()
            defaults.set(previous, forKey: key)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults.set(root.path, forKey: key)
        controller.seedCaptureForTesting(image: try ImageFixtures.solid(width: 2, height: 2, color: .blue), id: "shot")
        let response = await exportScreenshot(controller, method: AppConstants.saveScreenshotMethod, arguments: [
            "id": "shot", "name": "截图.png", "copy": true,
            AppConstants.screenshotRGBAKey: FlutterStandardTypedData(bytes: Data([23, 45, 67, 255])),
            AppConstants.screenshotWidthKey: 1, AppConstants.screenshotHeightKey: 1,
        ])
        XCTAssertEqual((response as? FlutterError)?.code, AppConstants.copyFailedError)
        let names = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        XCTAssertEqual(names.filter { $0.hasSuffix(".png") }.count, 1)
    }

    @MainActor
    func testPinOverlayStaysIndependentOfSelectionSession() throws {
        try WindowTests.require()
        let existing = Set(NSApp.windows.map { ObjectIdentifier($0) })
        let overlay = OverlayPanelController()
        let pins = PinOverlayController()
        defer {
            pins.closeAll()
            overlay.hide(sessionId: "pin-lifecycle")
        }

        let png = try ImageFixtures.png(width: 2, height: 2, color: .clear)
        let pinId = try XCTUnwrap(pins.pin(png: png, origin: NSPoint(x: 120, y: 180)))
        let panel = try XCTUnwrap(pins.firstPanel)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertEqual(panel.level, .statusBar)
        XCTAssertTrue(pins.isVisible(pinId: pinId))

        XCTAssertNil(pins.pin(png: Data([0, 1, 2, 3]), origin: NSPoint(x: 120, y: 180)))

        overlay.show(at: NSPoint(x: 250, y: 450), size: NSSize(width: 84, height: 36), sessionId: "pin-lifecycle")
        overlay.hide(sessionId: "pin-lifecycle")
        XCTAssertTrue(pins.isVisible(pinId: pinId))
        XCTAssertEqual(pins.count, 1)

        let second = try XCTUnwrap(pins.pin(png: png, origin: NSPoint(x: 200, y: 220)))
        XCTAssertEqual(pins.count, 2)
        panel.close()
        XCTAssertFalse(pins.isVisible(pinId: pinId))
        XCTAssertTrue(pins.isVisible(pinId: second))
        XCTAssertEqual(pins.count, 1)

        let created = NSApp.windows.filter { !existing.contains(ObjectIdentifier($0)) && $0 is PinPanel }
        XCTAssertFalse(created.isEmpty)

        let remaining = try XCTUnwrap(pins.firstPanel)
        let image = remaining.imageViewForTesting
        let beforeDrag = image.dragBeginCountForTesting
        let dragEvent = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: NSPoint(x: image.bounds.midX, y: image.bounds.midY),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: remaining.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1
            )
        )
        image.mouseDown(with: dragEvent)
        XCTAssertEqual(image.dragBeginCountForTesting, beforeDrag + 1)

        let beforeCloseDrag = image.dragBeginCountForTesting
        XCTAssertTrue(remaining.closeButtonForTesting.isHidden)
        XCTAssertNotNil(image.menu)
        remaining.cancelOperation(nil)
        XCTAssertEqual(image.dragBeginCountForTesting, beforeCloseDrag)
        XCTAssertEqual(pins.count, 0)
        XCTAssertFalse(pins.isVisible(pinId: second))
    }

    @MainActor
    func testScreenshotPinExportUsesEditedRGBAAndRejectsStaleId() async throws {
        try WindowTests.require()
        let controller = ScreenshotWindowController()
        defer { controller.shutdown() }

        let original = try ImageFixtures.solid(width: 8, height: 8, color: .red)
        controller.seedCaptureForTesting(image: original, id: "capture-1", width: 8, height: 8)
        var arguments: [String: Any] = [
            "id": "capture-1", "x": 40.0, "y": 80.0,
            AppConstants.screenshotRGBAKey: FlutterStandardTypedData(bytes: Data(repeating: 255, count: 64 * 16 * 4)),
            AppConstants.screenshotWidthKey: 64, AppConstants.screenshotHeightKey: 16,
        ]
        let pinResult = await exportScreenshot(controller, method: AppConstants.pinScreenshotMethod, arguments: arguments)
        let pinId = try XCTUnwrap(pinResult as? String)
        XCTAssertEqual(controller.pins.count, 1)
        let panel = try XCTUnwrap(controller.pins.firstPanel)
        let pixels = panel.pinnedImagePixelSizeForTesting
        XCTAssertEqual(Int(pixels.width), 64)
        XCTAssertEqual(Int(pixels.height), 16)

        arguments["id"] = "not-current"
        let staleResult = await exportScreenshot(controller, method: AppConstants.pinScreenshotMethod, arguments: arguments)
        let staleError = try XCTUnwrap(staleResult as? FlutterError)
        XCTAssertEqual(staleError.code, AppConstants.staleCaptureError)
        XCTAssertEqual(controller.pins.count, 1)

        panel.closeFromUserAction()
        XCTAssertEqual(controller.pins.count, 0)
        XCTAssertFalse(controller.pins.isVisible(pinId: pinId))
    }

    @MainActor
    func testSelectedPinClosesOnEscape() throws {
        try WindowTests.require()
        let pins = PinOverlayController()
        defer { pins.closeAll() }
        let png = try ImageFixtures.png(width: 2, height: 2, color: .clear)
        let firstId = try XCTUnwrap(pins.pin(png: png, origin: NSPoint(x: 80, y: 80)))
        let firstPanel = try XCTUnwrap(pins.firstPanel)
        let secondId = try XCTUnwrap(pins.pin(png: png, origin: NSPoint(x: 160, y: 160)))
        XCTAssertEqual(pins.count, 2)
        XCTAssertTrue(firstPanel.canBecomeKey)
        XCTAssertTrue(firstPanel.imageViewForTesting.acceptsFirstMouse(for: nil))

        let esc = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: firstPanel.windowNumber,
                context: nil,
                characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false,
                keyCode: 53
            )
        )
        firstPanel.keyDown(with: esc)
        XCTAssertFalse(pins.isVisible(pinId: firstId))
        XCTAssertTrue(pins.isVisible(pinId: secondId))
        XCTAssertEqual(pins.count, 1)
    }

    func testFrontmostWindowPixelCropMapsAppKitRectIntoImagePixels() {
        let display = NSRect(x: 0, y: 0, width: 100, height: 80)
        let window = NSRect(x: 10, y: 10, width: 40, height: 40)
        let crop = CaptureGeometry.pixelCrop(
            window: window,
            displayFrame: display,
            pixelWidth: 200,
            pixelHeight: 160
        )
        XCTAssertEqual(crop?.origin.x ?? -1, 20, accuracy: 0.01)
        XCTAssertEqual(crop?.origin.y ?? -1, 60, accuracy: 0.01)
        XCTAssertEqual(crop?.width ?? -1, 80, accuracy: 0.01)
        XCTAssertEqual(crop?.height ?? -1, 80, accuracy: 0.01)
        XCTAssertNil(
            CaptureGeometry.pixelCrop(
                window: NSRect(x: 400, y: 400, width: 10, height: 10),
                displayFrame: display,
                pixelWidth: 200,
                pixelHeight: 100
            )
        )
    }

}

final class WindowStartupTests: XCTestCase {
    @MainActor
    func testMainMenuUsesSimplifiedChineseAndSettingsShortcut() throws {
        XCTAssertEqual(Bundle.main.preferredLocalizations.first, "zh-Hans")
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let application = try XCTUnwrap(menu.items.first?.submenu)
        XCTAssertEqual(application.items.prefix(2).map(\.title), ["关于 TranSnap", "检查更新…"])
        let history = try XCTUnwrap(application.item(withTitle: "历史记录"))
        XCTAssertEqual(history.action, #selector(AppDelegate.showHistory(_:)))
        let settings = try XCTUnwrap(application.item(withTitle: "设置…"))
        XCTAssertEqual(settings.keyEquivalent, ",")
        XCTAssertEqual(settings.keyEquivalentModifierMask, .command)
        for title in ["编辑", "显示", "窗口", "帮助"] {
            XCTAssertNotNil(menu.item(withTitle: title)?.submenu)
        }
        XCTAssertNotNil(menu.item(withTitle: "帮助")?.submenu?.item(withTitle: "TranSnap 使用教程"))
    }

    @MainActor
    func testStatusMenuShowsHistoryInNormalAndLiveTranslationModes() throws {
        let controller = StatusBarController()
        for live in [false, true] {
            controller.setLiveAbort(live)
            let menu = controller.makeMenu()
            let history = try XCTUnwrap(menu.item(withTitle: "历史记录"))
            XCTAssertTrue(history.target === controller)
            XCTAssertTrue(history.isEnabled)
            XCTAssertNotNil(history.action)
            XCTAssertNil(menu.item(withTitle: "翻译历史"))
        }
    }

    @MainActor
    func testStatusMenuGroupsByTaskAndLiveTranslationHidesImageEntries() {
        let controller = StatusBarController()
        let titles = { controller.makeMenu().items.map { $0.isSeparatorItem ? "-" : $0.title } }
        let normal = titles()
        XCTAssertEqual(Array(normal.prefix(6)), ["翻译剪贴板文字", "翻译文档…", "-", "打开图片", "从剪贴板打开图片", "-"])
        XCTAssertFalse(normal.contains("停止采集"))
        XCTAssertEqual(Array(normal.suffix(3)), ["-", "检查更新", "退出"])

        controller.setLiveAbort(true)
        XCTAssertEqual(titles(), [
            "停止实时翻译", "-", "翻译剪贴板文字", "翻译文档…", "-", "历史记录", "设置", "-", "检查更新", "退出",
        ])
    }

    @MainActor
    func testOutsidePressReportsOnlyRetainedSelectionCard() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        var events: [[String: Any]] = []
        _ = bridge.onListen(withArguments: nil) { events.append($0 as! [String: Any]) }
        bridge.emitSelectionCaptured(text: "Hello", gesture: SelectionGesture.drag.rawValue, x: 300, y: 500, sourcePID: 100, sourceAppName: "Fixture")
        bridge.reportOutsidePress()
        XCTAssertEqual(events.count, 1)

        bridge.emitProvidedText("Clipboard", sourceAppName: "剪贴板", at: NSPoint(x: 300, y: 500))
        XCTAssertTrue(bridge.retainsResult)
        XCTAssertEqual(events.last?["gesture"] as? String, SelectionGesture.providedText.rawValue)
        let sessionId = events.last?["sessionId"] as? String
        bridge.sourceApplicationChanged(to: 200)
        XCTAssertTrue(bridge.hasSelection)
        bridge.reportOutsidePress()
        XCTAssertEqual(events.last?["type"] as? String, AppConstants.outsidePressedEvent)
        XCTAssertEqual(events.last?["sessionId"] as? String, sessionId)
        XCTAssertFalse(bridge.closeVisibleCard())
    }

    @MainActor
    func testPressInsideOwnWindowsKeepsCardAndPressInOtherAppsReportsOutside() async throws {
        let monitor = SelectionMonitor()
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: monitor)
        monitor.bridge = bridge
        monitor.start()
        var types: [String] = []
        _ = bridge.onListen(withArguments: nil) { types.append(($0 as! [String: Any])["type"] as! String) }
        bridge.emitProvidedText("Clipboard", sourceAppName: "剪贴板", at: NSPoint(x: 300, y: 500))
        XCTAssertTrue(bridge.retainsResult)

        let press = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        NSApp.sendEvent(press)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(types.contains(AppConstants.outsidePressedEvent))
        XCTAssertTrue(bridge.hasSelection)

        monitor.consumeMouse(type: .leftMouseDown, clickCount: 1, location: .zero, inOwnWindow: false)
        XCTAssertEqual(types.last, AppConstants.outsidePressedEvent)
    }

    @MainActor
    func testUnkeptCaptureResultNeedsConfirmationBeforeDiscard() {
        for phase in CapturePresentation.resultPhases {
            XCTAssertTrue(CapturePresentation.confirmsDiscard(phase: phase, kept: false))
            XCTAssertFalse(CapturePresentation.confirmsDiscard(phase: phase, kept: true))
        }
        XCTAssertFalse(CapturePresentation.confirmsDiscard(phase: .recording, kept: false))
        XCTAssertFalse(CapturePresentation.confirmsDiscard(phase: .preparing, kept: false))
    }

    @MainActor
    func testEngineOutlivesShutdownUntilScheduledFramesExpire() async {
        weak var released: FlutterEngine?
        autoreleasepool {
            let engine = FlutterEngine(name: "engine-release-test", project: nil, allowHeadlessExecution: false)
            released = engine
            WindowEngine.shutDown(engine)
        }
        XCTAssertNotNil(released)
        try? await Task.sleep(for: .seconds(AppConstants.engineReleaseDelay + 0.5))
        XCTAssertNil(released)
    }

    private static func answerCapabilities(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
        switch call.method {
        case AppConstants.capabilitiesMethod:
            reply(AppConstants.platformCapabilities)
        case AppConstants.documentInfoMethod:
            reply(FlutterError(code: AppConstants.badArgsError, message: "未打开文档", details: nil))
        default:
            reply(nil)
        }
    }

    @MainActor
    private func start(_ entrypoint: String) async -> WindowEngine.Started? {
        var pending: WindowEngine.Startup?
        let resources = await withCheckedContinuation { continuation in
            pending = WindowEngine.start(name: "startup-test-\(UUID().uuidString)", entrypoint: entrypoint,
                channel: AppConstants.settingsChannel, handler: Self.answerCapabilities) { started in
                    continuation.resume(returning: started)
                }
        }
        withExtendedLifetime(pending) {}
        return resources
    }

    @MainActor
    func testAllWindowEntrypointsAcknowledgeWithoutAWindow() async throws {
        for entrypoint in [AppConstants.settingsEntrypoint, AppConstants.permissionWizardEntrypoint,
                           AppConstants.historyEntrypoint, AppConstants.screenshotEntrypoint,
                           AppConstants.captureEntrypoint, AppConstants.documentEntrypoint,
                           AppConstants.captionEntrypoint, AppConstants.meetingEntrypoint] {
            let begin = ContinuousClock.now
            let outcome = await start(entrypoint)
            let elapsed = (ContinuousClock.now - begin).components
            let milliseconds = Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
            print("WINDOW_STARTUP_MEASURE entrypoint=\(entrypoint) milliseconds=\(milliseconds) ready=\(outcome != nil)")
            let started = try XCTUnwrap(outcome)
            XCTAssertNil(started.flutter.view.window)
            started.channel.setMethodCallHandler(nil)
            WindowEngine.shutDown(started.engine)
        }
    }

    @MainActor
    func testMissingEntrypointFailsAndNextStartupSucceeds() async throws {
        let clock = ContinuousClock.now
        let failed = await start("missingWindowStartupTestEntrypoint")
        XCTAssertNil(failed)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - clock, .seconds(AppConstants.windowStartupTimeout))
        let outcome = await start(AppConstants.settingsEntrypoint)
        let retry = try XCTUnwrap(outcome)
        retry.channel.setMethodCallHandler(nil)
        WindowEngine.shutDown(retry.engine)
    }

    @MainActor
    func testCancellationBeforeRunAndDuringStartupDoesNotDeliver() async throws {
        let cancelled = expectation(description: "取消后不得交付资源或失败")
        cancelled.isInverted = true
        let beforeRun = WindowEngine.start(name: "cancel-before-run", entrypoint: AppConstants.settingsEntrypoint,
            channel: AppConstants.settingsChannel, handler: { _, reply in reply(nil) }) { _ in cancelled.fulfill() }
        beforeRun.cancel()
        let duringRun = WindowEngine.start(name: "cancel-during-run", entrypoint: "missingWindowStartupTestEntrypoint",
            channel: AppConstants.settingsChannel, handler: { _, reply in reply(nil) }) { _ in cancelled.fulfill() }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { duringRun.cancel(); continuation.resume() }
        }
        await fulfillment(of: [cancelled], timeout: AppConstants.windowStartupTimeout + 0.2)
        withExtendedLifetime((beforeRun, duringRun)) {}
    }

    @MainActor
    private func visibleWindow(title: String) async throws -> NSWindow {
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            NSApp.windows.contains { $0.title == title && $0.isVisible }
        }, object: nil)
        await fulfillment(of: [visible], timeout: 6)
        return try XCTUnwrap(NSApp.windows.first { $0.title == title && $0.isVisible })
    }

    @MainActor
    func testSettingsMergesPendingOpenAndReusesClosedWindow() async throws {
        try WindowTests.require()
        let settings = AuxiliaryWindowController.settings()
        settings.routeRequest = Self.answerCapabilities
        settings.show()
        settings.shutdown()
        await Task.yield()
        XCTAssertFalse(NSApp.windows.contains { $0.title == "权限" && $0.isVisible })
        settings.show()
        settings.show()
        let window = try await visibleWindow(title: "权限")
        let bounds = try XCTUnwrap(window.screen).visibleFrame
        let minimum = NSSize(width: min(bounds.width, 760), height: min(bounds.height, 640))
        XCTAssertEqual(window.minSize, minimum)
        XCTAssertGreaterThanOrEqual(window.frame.width, minimum.width)
        XCTAssertGreaterThanOrEqual(window.frame.height, minimum.height)
        let flutter = try XCTUnwrap(window.contentViewController?.children.first as? FlutterViewController)
        XCTAssertEqual(NSApp.windows.filter { $0.title == "权限" && $0.isVisible }.count, 1)
        window.close()
        XCTAssertFalse(window.isVisible)
        settings.show()
        let reopened = try await visibleWindow(title: "权限")
        XCTAssertEqual(reopened.minSize, minimum)
        XCTAssertTrue(reopened === window)
        XCTAssertTrue((reopened.contentViewController?.children.first as? FlutterViewController)?.engine === flutter.engine)
        reopened.close()
        withExtendedLifetime(settings) {}
    }

    @MainActor
    func testAuxiliaryCloseCancelsPendingAndReopensWithNewEngine() async throws {
        try WindowTests.require()
        let title = "startup-lifecycle-test"
        let controller = AuxiliaryWindowController(engineName: "startup-lifecycle", entrypoint: AppConstants.historyEntrypoint,
            title: title, size: NSSize(width: 560, height: 720))
        controller.routeRequest = Self.answerCapabilities
        defer { controller.close() }
        controller.show()
        controller.show()
        controller.close()
        await Task.yield()
        XCTAssertFalse(NSApp.windows.contains { $0.title == title && $0.isVisible })
        controller.show()
        controller.show()
        let window = try await visibleWindow(title: title)
        let flutter = try XCTUnwrap(window.contentViewController?.children.first as? FlutterViewController)
        XCTAssertEqual(NSApp.windows.filter { $0.title == title && $0.isVisible }.count, 1)
        controller.close()
        XCTAssertFalse(window.isVisible)
        controller.show()
        let reopened = try await visibleWindow(title: title)
        let next = try XCTUnwrap(reopened.contentViewController?.children.first as? FlutterViewController)
        XCTAssertFalse(next.engine === flutter.engine)
    }

    func testOverlayTooltipBubbleFrame() {
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let size = NSSize(width: 44, height: 24)
        let anchor = NSRect(x: 920, y: 700, width: 32, height: 32)
        let above = OverlayTooltipBubble.frame(size: size, anchor: anchor, screen: screen)
        XCTAssertEqual(above.minY, 738, accuracy: 0.5)
        XCTAssertEqual(above.midX, 936, accuracy: 0.5)

        let topAnchor = NSRect(x: 960, y: 760, width: 32, height: 32)
        let clampedAndFlipped = OverlayTooltipBubble.frame(size: size, anchor: topAnchor, screen: screen)
        XCTAssertEqual(clampedAndFlipped.maxY, 754, accuracy: 0.5)
        XCTAssertLessThanOrEqual(clampedAndFlipped.maxX, 994)
    }

    func testTutorialRoutingDecisionAndActionHighlights() {
        XCTAssertTrue(TutorialRouting.shouldShowTutorial(accessibility: true, screenAccess: true, finished: false))
        XCTAssertFalse(TutorialRouting.shouldShowTutorial(accessibility: false, screenAccess: true, finished: false))
        XCTAssertFalse(TutorialRouting.shouldShowTutorial(accessibility: true, screenAccess: false, finished: false))
        XCTAssertFalse(TutorialRouting.shouldShowTutorial(accessibility: true, screenAccess: true, finished: true))

        XCTAssertEqual(
            TutorialRouting.highlightActions(for: "ocr"),
            [AppConstants.screenshotOcrCopyAction, AppConstants.screenshotOcrTranslateAction]
        )
        XCTAssertEqual(
            TutorialRouting.highlightActions(for: "recording"),
            [AppConstants.screenshotRecordAction, AppConstants.screenshotLiveAction]
        )
        XCTAssertTrue(TutorialRouting.highlightActions(for: "input").isEmpty)
        XCTAssertTrue(TutorialRouting.highlightActions(for: nil).isEmpty)
    }

    func testExcludedWindowIDsAndFrontmostCropExcludeOnlyControlWindows() {
        let entries: [(isVisible: Bool, windowNumber: Int, identifier: NSUserInterfaceItemIdentifier?)] = [
            (true, 10, nil),
            (true, 20, AppConstants.captureControlWindowIdentifier),
            (true, 30, AppConstants.liveOverlayWindowIdentifier),
            (false, 40, AppConstants.captureControlWindowIdentifier),
            (true, 0, AppConstants.captureControlWindowIdentifier),
        ]

        XCTAssertEqual(
            DisplayCapture.excludedWindowIDs(from: entries, includingLiveOverlay: false),
            Set([CGWindowID(20)])
        )
        XCTAssertEqual(
            DisplayCapture.excludedWindowIDs(from: entries, includingLiveOverlay: true),
            Set([CGWindowID(20), CGWindowID(30)])
        )

        let display = NSRect(x: 0, y: 0, width: 100, height: 100)
        let primaryMaxY = (NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main)?.frame.maxY ?? 100
        let windows: [[String: Any]] = [
            [
                kCGWindowNumber as String: NSNumber(value: 20),
                kCGWindowLayer as String: 0,
                kCGWindowAlpha as String: 1.0,
                kCGWindowBounds as String: ["X": CGFloat(0), "Y": primaryMaxY - 90, "Width": CGFloat(80), "Height": CGFloat(80)],
            ],
            [
                kCGWindowNumber as String: NSNumber(value: 10),
                kCGWindowLayer as String: 0,
                kCGWindowAlpha as String: 1.0,
                kCGWindowBounds as String: ["X": CGFloat(20), "Y": primaryMaxY - 70, "Width": CGFloat(50), "Height": CGFloat(50)],
            ],
        ]
        let crop = CaptureGeometry.frontmostWindowPixelCrop(
            from: windows,
            displayFrame: display,
            pixelWidth: 200,
            pixelHeight: 200,
            excludedWindowIDs: Set([CGWindowID(20)])
        )
        XCTAssertEqual(crop?.origin.x ?? -1, 40, accuracy: 0.5)
        XCTAssertEqual(crop?.width ?? -1, 100, accuracy: 0.5)
    }

    func testShortcutRecorderPreservesDigitsWithShiftAndToolbarSlotMapping() {
        XCTAssertEqual(ShortcutRecorder.label(for: 19, fallback: "@"), "2")
        XCTAssertEqual(ShortcutRecorder.label(for: 20, fallback: "#"), "3")
        XCTAssertEqual(ShortcutRecorder.label(for: 29, fallback: ")"), "0")
        XCTAssertEqual(ShortcutRecorder.label(for: 17, fallback: "t"), "T")
        XCTAssertEqual(ShortcutRecorder.label(for: 36, fallback: "\r"), "Return")

        let cmd1 = ScreenshotWindowController.toolbarSlot(
            for: SelectionMonitor.HotKeyBinding(keyCode: 18, modifiers: UInt32(cmdKey))
        )
        XCTAssertEqual(cmd1?.modifiers, 8)
        XCTAssertEqual(cmd1?.digit, 1)

        let ctrlOpt6 = ScreenshotWindowController.toolbarSlot(
            for: SelectionMonitor.HotKeyBinding(keyCode: 22, modifiers: UInt32(controlKey | optionKey))
        )
        XCTAssertEqual(ctrlOpt6?.modifiers, 3)
        XCTAssertEqual(ctrlOpt6?.digit, 6)

        XCTAssertNil(
            ScreenshotWindowController.toolbarSlot(
                for: SelectionMonitor.HotKeyBinding(keyCode: 19, modifiers: UInt32(cmdKey | shiftKey))
            )
        )
        for (index, code) in [26, 28, 25, 29, 27, 24].enumerated() {
            let slot = ScreenshotWindowController.toolbarSlot(
                for: SelectionMonitor.HotKeyBinding(keyCode: UInt32(code), modifiers: UInt32(cmdKey))
            )
            XCTAssertEqual(slot?.digit, index + 7)
        }
        XCTAssertNil(
            ScreenshotWindowController.toolbarSlot(
                for: SelectionMonitor.HotKeyBinding(keyCode: 81, modifiers: UInt32(cmdKey))
            )
        )
    }

    func testAppPreferencesSnapshotDefaultsAndExplicitValues() {
        let empty = AppPreferencesSnapshot(raw: [:])
        XCTAssertFalse(empty.automatic)
        XCTAssertTrue(empty.excludedApps.isEmpty)
        XCTAssertEqual(empty.mcpControlMode, .off)
        for mode in MCPControlMode.allCases {
            XCTAssertEqual(AppPreferencesSnapshot(raw: [AppConstants.mcpControlModeKey: mode.rawValue]).mcpControlMode, mode)
        }
        XCTAssertEqual(AppPreferencesSnapshot(raw: [AppConstants.mcpControlModeKey: "invalid"]).mcpControlMode, .off)
        XCTAssertTrue(empty.liveRecording)
        XCTAssertFalse(empty.screenshotIncludesCursor)
        XCTAssertEqual(empty.scrollCaptureMode, .manual)
        XCTAssertEqual(empty.gifFramesPerSecond, 10)
        XCTAssertNil(empty.gifMaximumWidth)
        XCTAssertTrue(empty.toolbarPayload.isEmpty)

        let populated = AppPreferencesSnapshot(raw: [
            AppConstants.automaticKey: true,
            AppConstants.excludedAppsKey: ["com.example.App": "App", "com.apple.Terminal": "Terminal"],
            AppConstants.liveRecordingKey: false,
            AppConstants.screenshotIncludesCursorKey: true,
            AppConstants.scrollCaptureModeKey: ScrollCaptureMode.automatic.rawValue,
            AppConstants.gifFramesPerSecondKey: 24,
            AppConstants.gifMaximumWidthKey: 1280,
            AppConstants.screenshotToolbarColumnsKey: 4,
            AppConstants.stickersKey: ["s1"],
            "unrelatedKey": "ignored",
        ])
        XCTAssertTrue(populated.automatic)
        XCTAssertEqual(populated.excludedApps, ["com.example.App", "com.apple.Terminal"])
        XCTAssertFalse(populated.liveRecording)
        XCTAssertTrue(populated.screenshotIncludesCursor)
        XCTAssertEqual(populated.scrollCaptureMode, .automatic)
        XCTAssertEqual(populated.gifFramesPerSecond, 24)
        XCTAssertEqual(populated.gifMaximumWidth, 1280)
        XCTAssertEqual(populated.toolbarPayload.count, 2)
        XCTAssertEqual(populated.toolbarPayload[AppConstants.screenshotToolbarColumnsKey] as? Int, 4)
        XCTAssertNil(populated.toolbarPayload["unrelatedKey"])
    }

    @MainActor
    func testFloatingOverlayPanelMakePanelConfiguresWindowProperties() {
        let frame = NSRect(x: 40, y: 60, width: 320, height: 180)
        let id = NSUserInterfaceItemIdentifier("test.floating.panel")
        let panel = FloatingOverlayPanel.makePanel(
            frame: frame,
            level: .screenSaver,
            ignoresMouseEvents: false,
            identifier: id,
            collectionBehavior: [.canJoinAllSpaces, .stationary]
        )
        XCTAssertEqual(panel.level, .screenSaver)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.identifier, id)
        XCTAssertFalse(panel.isOpaque)
        XCTAssertTrue(panel.isFloatingPanel)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertFalse(panel.isReleasedWhenClosed)
        XCTAssertTrue(panel.styleMask.contains(.borderless))
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.collectionBehavior.contains(.stationary))
        XCTAssertEqual(panel.frame.size.width, 320, accuracy: 0.5)
        XCTAssertEqual(panel.frame.size.height, 180, accuracy: 0.5)
    }

    @MainActor
    func testChannelBoundaryValidationRejectsMalformedPayloads() {
        let bridge = MacPlatformBridge(overlay: OverlayPanelController(), selectionMonitor: SelectionMonitor())
        for method in [
            AppConstants.perfMarkMethod,
            AppConstants.publishLiveRegionMethod,
            AppConstants.publishScreenshotTranslationMethod,
        ] {
            var reply: Any?
            bridge.handle(FlutterMethodCall(methodName: method, arguments: nil)) { reply = $0 }
            XCTAssertEqual((reply as? FlutterError)?.code, AppConstants.badArgsError, method)
        }

        let screenshot = ScreenshotWindowController(pasteboard: NSPasteboard.withUniqueName())
        defer { screenshot.shutdown() }
        var screenshotReply: Any?
        screenshot.handle(FlutterMethodCall(methodName: AppConstants.perfMarkMethod, arguments: ["stage": 123])) {
            screenshotReply = $0
        }
        XCTAssertEqual((screenshotReply as? FlutterError)?.code, AppConstants.badArgsError)

        let capture = CaptureWindowController(screenshot: screenshot)
        XCTAssertThrowsError(
            try capture.prepare(source: ["kind": CaptureTarget.display.rawValue], scrolling: false, region: nil)
        )
    }
}

import AppKit
import ApplicationServices
import Darwin
import ScreenCaptureKit
import AVFoundation
let args = CommandLine.arguments
let isSceneProcess = args[2] == "--scene"
let base = isSceneProcess ? args[1] : args[2]
let allowed: Set<String> = ["com.apple.TextEdit", "com.coolyang.transnap", "local.demo.canvas"]
func recordingApp(_ application: NSRunningApplication) -> Bool {
    application == .current || allowed.contains(application.bundleIdentifier ?? "")
}
func otherVisibleApps() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
        $0.activationPolicy == .regular && !$0.isHidden && !recordingApp($0)
    }
}
func recordScenes(_ scenes: [String]) -> Int32 {
    let visible = otherVisibleApps()
    var child: Process?
    var interrupted: Int32 = 0
    let signals = [SIGHUP, SIGINT, SIGTERM].map { number in
        signal(number, { _ in })
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            interrupted = number
            if let child, child.isRunning { child.terminate() }
        }
        source.resume()
        return source
    }
    var status: Int32 = 0
    for (index, name) in scenes.enumerated() {
        if index > 0 { RunLoop.current.run(until: Date(timeIntervalSinceNow: 1)) }
        if interrupted != 0 { break }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: args[0])
        process.arguments = [base, "--scene", name]
        child = process
        do {
            try process.run()
        } catch {
            print("STOP:", error.localizedDescription)
            status = 1
            break
        }
        process.waitUntilExit()
        status = process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
        if status != 0 || interrupted != 0 { break }
    }
    for application in visible where !application.isTerminated {
        if !application.unhide() && application.isHidden && !application.isTerminated {
            print("Could not restore", application.localizedName ?? String(application.processIdentifier))
            if status == 0 { status = 1 }
        }
    }
    signals.forEach { $0.cancel() }
    return interrupted == 0 ? status : 128 + interrupted
}
if !isSceneProcess { exit(recordScenes([args[1]] + args.dropFirst(3))) }
let scene = args[3]
func fail(_ m: String) -> Never { print("STOP:", m); try? FileManager.default.removeItem(atPath: base + "/out/" + scene + ".mov"); exit(2) }
func front() -> NSRunningApplication? { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication } }
func guardFront() {
    guard let application = front() else { fail("no frontmost application") }
    if !recordingApp(application) { fail("frontmost \(application.localizedName ?? String(application.processIdentifier))") }
}
func hideOtherApps() {
    let recorder = NSRunningApplication.current
    DispatchQueue.main.sync { NSApp.activate() }
    if front() != recorder {
        let element = AXUIElementCreateApplication(recorder.processIdentifier)
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        let deadline = Date(timeIntervalSinceNow: 3)
        while front() != recorder && Date() < deadline { pause(0.05) }
    }
    guard front() == recorder else { fail("could not bring demo to the front") }
    let others = otherVisibleApps()
    for application in others {
        guard front() == recorder else { fail("demo lost the foreground before hiding apps") }
        if !application.hide() && !application.isTerminated {
            fail("could not hide \(application.localizedName ?? String(application.processIdentifier))")
        }
    }
    let deadline = Date(timeIntervalSinceNow: 3)
    while others.contains(where: { !$0.isTerminated && !$0.isHidden }) {
        guard Date() < deadline else { fail("apps still visible before recording") }
        pause(0.05)
    }
}
func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
let src = CGEventSource(stateID: .hidSystemState)
func move(_ p: CGPoint, _ t: Double = 0.6) {
    let a = CGEvent(source: nil)!.location; let n = max(2, Int(t * 60))
    for i in 1...n { let k = Double(i) / Double(n), e = k * k * (3 - 2 * k)
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: a.x + (p.x - a.x) * e, y: a.y + (p.y - a.y) * e), mouseButton: .left)!.post(tap: .cghidEventTap); usleep(16000) }
}
func click(_ p: CGPoint, count: Int = 1) { move(p); guardFront()
    for c in 1...count { for t in [CGEventType.leftMouseDown, .leftMouseUp] { let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!; e.setIntegerValueField(.mouseEventClickState, value: Int64(c)); e.post(tap: .cghidEventTap); usleep(35000) } } }
func drag(_ a: CGPoint, _ b: CGPoint, _ t: Double = 0.9) { move(a); guardFront()
    CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: a, mouseButton: .left)!.post(tap: .cghidEventTap); usleep(80000)
    let n = Int(t * 60); for i in 1...n { let k = Double(i) / Double(n); CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k), mouseButton: .left)!.post(tap: .cghidEventTap); usleep(16000) }
    usleep(80000); CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: b, mouseButton: .left)!.post(tap: .cghidEventTap) }
func scroll(_ dy: Int) { for _ in 0..<abs(dy) { guardFront(); CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1, wheel1: dy < 0 ? -3 : 3, wheel2: 0, wheel3: 0)!.post(tap: .cghidEventTap); usleep(16000) } }
func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], held: Double = 0.04) { guardFront()
    for d in [true, false] { let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: d)!; e.flags = flags; e.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: d ? held : 0.04) } }
func type(_ s: String) { for ch in s { guardFront(); for d in [true, false] { let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: d)!; var u = Array(String(ch).utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u); e.flags = []; e.post(tap: .cghidEventTap) }; usleep(38000) } }
func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil }
func place(_ r: CGRect) {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first else { fail("no TextEdit") }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    guard let w = attr(root, "AXFocusedWindow") else { fail("no window") }
    var o = r.origin, s = r.size
    let win = w as! AXUIElement
    for _ in 0..<3 {
        AXUIElementSetAttributeValue(win, "AXPosition" as CFString, AXValueCreate(.cgPoint, &o)!)
        AXUIElementSetAttributeValue(win, "AXSize" as CFString, AXValueCreate(.cgSize, &s)!)
        pause(0.4)
    }
    DispatchQueue.main.sync { backdrop.orderFrontRegardless() }; pause(0.3)
    AXUIElementPerformAction(win, "AXRaise" as CFString); DispatchQueue.main.sync { _ = app.activate() }; pause(0.6)
    var at = CGPoint.zero; if let v = attr(win, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &at) }; print("window at", at)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let display = NSScreen.screens[0]
let displayID = (display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
let screen = display.frame
let previewBottom = min(screen.height, (screen.maxY - display.visibleFrame.minY + 10).rounded(.up))
let region = ["g", "h"].contains(scene) ? CGRect(x: 266, y: 84, width: screen.width - 266, height: previewBottom - 84) : CGRect(x: 276, y: 120, width: 960, height: 660)
let backdrop = NSWindow(contentRect: screen, styleMask: [.borderless], backing: .buffered, defer: false)
let view = NSView(frame: screen); view.wantsLayer = true
let g = CAGradientLayer(); g.frame = screen; g.colors = [NSColor(srgbRed: 0.90, green: 0.88, blue: 0.97, alpha: 1).cgColor, NSColor(srgbRed: 0.84, green: 0.91, blue: 0.98, alpha: 1).cgColor]; g.startPoint = .init(x: 0, y: 1); g.endPoint = .init(x: 1, y: 0)
view.layer?.addSublayer(g); backdrop.contentView = view; backdrop.ignoresMouseEvents = true
backdrop.orderFrontRegardless()
let light = NSWorkspace.OpenConfiguration(); light.arguments = ["-NSRequiresAquaSystemAppearance", "YES", "-ApplePersistenceIgnoreState", "YES"]
func quitIdleTextEdit() {
    guard let a = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first else { return }
    let windows = attr(AXUIElementCreateApplication(a.processIdentifier), "AXWindows") as? [AXUIElement] ?? []
    if !windows.isEmpty { fail("TextEdit has \(windows.count) windows") }
    a.terminate(); pause(1.5)
}
func open(_ name: String) throws {
    let source = URL(fileURLWithPath: base + "/documents/" + name)
    let directory = URL(fileURLWithPath: base + "/out/documents", isDirectory: true)
    let copy = directory.appendingPathComponent(source.lastPathComponent)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(contentsOf: source).write(to: copy, options: .atomic)
    let sem = DispatchSemaphore(value: 0)
    DispatchQueue.main.async {
        NSWorkspace.shared.open([copy], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: light) { _, error in
            if let error { fail(error.localizedDescription) }
            sem.signal()
        }
    }
    sem.wait(); pause(1.5)
}
final class Rec: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    let done = DispatchSemaphore(value: 0)
    func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) { done.signal() }
    func recordingOutput(_ o: SCRecordingOutput, didFailWithError e: Error) { print("rec", e); done.signal() }
}
func record(_ body: () throws -> Void) throws {
    let out = base + "/out/" + scene + ".mov"; try? FileManager.default.removeItem(atPath: out)
    let rec = Rec(); var stream: SCStream?; let ready = DispatchSemaphore(value: 0)
    Task {
        defer { ready.signal() }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let displayID, let source = content.displays.first(where: { $0.displayID == displayID }) else {
                print("stream", "Main display unavailable")
                return
            }
            let c = SCStreamConfiguration(); c.sourceRect = region; c.width = Int(region.width) * 2; c.height = Int(region.height) * 2; c.showsCursor = true; c.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            let s = SCStream(filter: SCContentFilter(display: source, excludingWindows: []), configuration: c, delegate: rec)
            let rc = SCRecordingOutputConfiguration(); rc.outputURL = URL(fileURLWithPath: out); rc.outputFileType = .mov
            try s.addRecordingOutput(SCRecordingOutput(configuration: rc, delegate: rec)); try await s.startCapture(); stream = s
        } catch {
            print("stream", error)
        }
    }
    ready.wait(); guard let stream else { fail("no stream") }
    pause(1)
    let result = Result(catching: body)
    if case .success = result { pause(1) }
    Task { try? await stream.stopCapture() }
    _ = rec.done.wait(timeout: .now() + 8)
    try result.get()
    print("saved", out, FileManager.default.fileExists(atPath: out))
}
let cmd: CGEventFlags = .maskCommand, cs: CGEventFlags = [.maskCommand, .maskShift]
func quitDoc() { DispatchQueue.main.sync { _ = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first?.activate() }; pause(0.8); guardFront(); if front()?.bundleIdentifier == "com.apple.TextEdit" { key(13, cmd) } }
var console: NSWindow!
let log = NSTextView()
func showConsole(_ n: [Double]) {
    let r = CGRect(x: n[0], y: screen.height - n[1] - n[3], width: n[2], height: n[3])
    console = NSWindow(contentRect: r, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    console.title = "Pi Agent · TranSnap MCP"; console.titlebarAppearsTransparent = true; console.appearance = NSAppearance(named: .darkAqua)
    console.backgroundColor = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.14, alpha: 1); console.setFrame(r, display: true)
    let output = NSScrollView(frame: CGRect(x: 16, y: 10, width: r.width - 32, height: r.height - 48))
    output.drawsBackground = false
    output.autoresizingMask = [.width, .height]
    log.frame = CGRect(origin: .zero, size: output.contentSize)
    log.drawsBackground = false
    log.isEditable = false
    log.isVerticallyResizable = true
    log.minSize = output.contentSize
    log.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    log.autoresizingMask = [.width]
    log.textContainer?.widthTracksTextView = true
    output.documentView = log
    console.contentView!.addSubview(output); console.ignoresMouseEvents = true; console.orderFrontRegardless()
}
func append(_ s: String) {
    let c: NSColor = s.hasPrefix("▸") ? NSColor(srgbRed: 0.75, green: 0.68, blue: 1, alpha: 1) : s.hasPrefix("  ✓") ? .systemGreen : s.hasPrefix("  ✗") ? .systemRed : .white
    log.textStorage!.append(NSAttributedString(string: s + "\n", attributes: [.font: NSFont.monospacedSystemFont(ofSize: scene == "h" ? 11.5 : 14, weight: .regular), .foregroundColor: c]))
    log.scrollToEndOfDocument(nil)
}
struct AgentFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
func runAgent(_ limit: Double) throws {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [base + (scene == "h" ? "/mcp/agenth.sh" : "/mcp/agent.sh")]
    process.currentDirectoryURL = URL(fileURLWithPath: base)
    process.standardOutput = pipe
    let processDone = DispatchSemaphore(value: 0)
    let outputDone = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in processDone.signal() }
    let stopAgent = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    defer {
        DispatchQueue.main.sync {
            signal(SIGTERM, SIG_DFL)
            stopAgent.cancel()
        }
    }
    try DispatchQueue.main.sync {
        signal(SIGTERM, { _ in })
        stopAgent.setEventHandler {
            if process.processIdentifier > 0 { kill(-process.processIdentifier, SIGKILL) }
            fail("recording interrupted")
        }
        stopAgent.resume()
        try process.run()
    }
    let deadline = DispatchTime.now() + limit
    DispatchQueue.global().async {
        var pending = Data()
        let reader = pipe.fileHandleForReading
        while true {
            let bytes = reader.availableData
            guard !bytes.isEmpty else { break }
            pending.append(bytes)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[..<newline], as: UTF8.self)
                pending.removeSubrange(...newline)
                if !line.isEmpty { DispatchQueue.main.async { append(line) } }
            }
        }
        if !pending.isEmpty {
            let line = String(decoding: pending, as: UTF8.self)
            DispatchQueue.main.async { append(line) }
        }
        outputDone.signal()
    }
    let failure: String
    if processDone.wait(timeout: deadline) == .timedOut {
        failure = "Pi Agent timed out after \(limit) seconds"
    } else if process.terminationReason != .exit || process.terminationStatus != 0 {
        failure = "Pi Agent script failed with status \(process.terminationStatus)"
    } else if outputDone.wait(timeout: deadline) == .timedOut {
        failure = "Pi Agent output timed out after \(limit) seconds"
    } else {
        return
    }
    let group = -process.processIdentifier
    if kill(group, SIGTERM) == 0 {
        pause(0.2)
        kill(group, SIGKILL)
    }
    process.waitUntilExit()
    throw AgentFailure(message: "\(failure). See out/\(scene).err and out/\(scene).log.")
}
DispatchQueue.global().async {
    hideOtherApps()
    let lines = try! String(contentsOfFile: base + "/scenes/" + scene + ".txt", encoding: .utf8).split(separator: "\n").map(String.init)
    func run(_ l: String) throws {
        let w = l.split(separator: " ", maxSplits: 1).map(String.init); let rest = w.count > 1 ? w[1] : ""
        let n = rest.split(separator: " ").compactMap { Double($0) }
        switch w[0] {
        case "open": quitIdleTextEdit(); try open(rest)
        case "place": place(CGRect(x: n[0], y: n[1], width: n[2], height: n[3]))
        case "move": move(CGPoint(x: n[0], y: n[1]))
        case "click": click(CGPoint(x: n[0], y: n[1]), count: n.count > 2 ? Int(n[2]) : 1)
        case "drag": drag(CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3]))
        case "scroll": scroll(Int(n[0]))
        case "hold": key(CGKeyCode(n[0]), held: n[1])
        case "key": key(CGKeyCode(n[0]), rest.contains("cs") ? cs : rest.contains("cmd") ? cmd : [])
        case "type": type(rest)
        case "pause": pause(n[0])
        case "stop": let p = Process(); p.executableURL = URL(fileURLWithPath: base + "/out/bin/stop"); try! p.run(); p.waitUntilExit()
        case "console": DispatchQueue.main.sync { showConsole(n) }; pause(0.5)
        case "agent": try runAgent(n[0]); pause(2)
        case "canvas":
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: base + "/out/bin/Canvas.app"), configuration: NSWorkspace.OpenConfiguration()) { _, e in if let e { print(e) }; sem.signal() } }
            sem.wait(); pause(1.2)
        case "uncanvas": NSRunningApplication.runningApplications(withBundleIdentifier: "local.demo.canvas").forEach { $0.terminate() }; pause(0.5)
        case "discard":
            let t = NSRunningApplication.runningApplications(withBundleIdentifier: "com.coolyang.transnap").first!
            for w in attr(AXUIElementCreateApplication(t.processIdentifier), "AXWindows") as? [AXUIElement] ?? [] where (attr(w, "AXTitle") as? String ?? "").hasPrefix("录制") {
                if let b = attr(w, "AXCloseButton") { print("close", AXUIElementPerformAction(b as! AXUIElement, "AXPress" as CFString).rawValue) }
            }
            pause(1)
        case "raise":
            let t = NSRunningApplication.runningApplications(withBundleIdentifier: "com.coolyang.transnap").first!
            for w in attr(AXUIElementCreateApplication(t.processIdentifier), "AXWindows") as? [AXUIElement] ?? [] {
                var z = CGSize.zero; if let v = attr(w, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &z) }
                print("window", attr(w, "AXTitle") as? String ?? "", z)
                if z.width == 800 { AXUIElementPerformAction(w, "AXRaise" as CFString) }
            }
            DispatchQueue.main.sync { _ = t.activate() }; pause(0.8)
        case "close": quitDoc()
        default: fail("unknown \(l)")
        }
    }
    let r = lines.firstIndex(of: "record")!, e = lines.firstIndex(of: "end") ?? lines.count
    do {
        try lines[..<r].forEach(run)
        let recording = Result { try record { try lines[(r + 1)..<e].forEach(run) } }
        if e < lines.count { try lines[(e + 1)...].forEach(run) }
        try recording.get()
    } catch {
        fail(error.localizedDescription)
    }
    exit(0)
}
app.run()

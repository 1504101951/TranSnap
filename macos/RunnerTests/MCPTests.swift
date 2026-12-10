import AppKit
import Carbon
import Darwin
import XCTest

@testable import TranSnap

final class MCPTests: XCTestCase {
    private final class Output {
        private let lock = NSLock()
        private var messages: [[String: Any]] = []
        private(set) var raw: [String] = []
        var expectation: XCTestExpectation?
        var expectedCount = 0

        func append(_ data: Data) {
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                XCTFail("会话写出的行不是 JSON 对象：\(String(decoding: data, as: UTF8.self))")
                return
            }
            lock.lock()
            messages.append(object)
            raw.append(String(decoding: data, as: UTF8.self))
            let reached = messages.count == expectedCount
            lock.unlock()
            if reached { expectation?.fulfill() }
        }

        var all: [[String: Any]] {
            lock.lock()
            defer { lock.unlock() }
            return messages
        }
    }

    private var socketPath = ""
    private var server: MCPCaptureServer?

    override func setUp() {
        socketPath = NSTemporaryDirectory() + "mcp-\(UUID().uuidString.prefix(8)).sock"
    }

    @MainActor
    override func tearDown() {
        server?.stop()
        server = nil
        unlink(socketPath)
    }

    @MainActor
    private func startServer(run: @escaping MCPCaptureServer.Run) {
        let server = MCPCaptureServer(
            controlMode: { .ask }, run: run, isTrustedPeer: { _ in true }
        )
        server.start(path: socketPath)
        self.server = server
    }

    private func exchange(_ lines: [String], count: Int) async -> [[String: Any]] {
        await exchangeOutput(lines, count: count).all
    }

    private func exchangeOutput(_ lines: [String], count: Int) async -> Output {
        let output = Output()
        let done = expectation(description: "收到 \(count) 条输出")
        output.expectation = done
        output.expectedCount = count
        let session = MCPHelperSession(socketPath: socketPath, version: "test") { output.append($0) }
        lines.forEach { session.receive(Data($0.utf8)) }
        await fulfillment(of: [done], timeout: 10)
        return output
    }

    private func toolResult(_ message: [String: Any]) -> (content: [[String: Any]], isError: Bool) {
        let result = message["result"] as! [String: Any]
        return (result["content"] as! [[String: Any]], result["isError"] as! Bool)
    }

    private func textImage(width: Int, height: Int, text: String, x: CGFloat, baseline: CGFloat) throws -> Data {
        let context = try ImageFixtures.bitmapContext(width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(at: NSPoint(x: x, y: baseline), withAttributes: [
            .font: NSFont.systemFont(ofSize: 96), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
        let image = try XCTUnwrap(context.makeImage())
        return try PNGEncoding.data(image, scale: 1)
    }

    func testEnvelopeErrorsAndNotificationsFollowJsonRpc() async {
        let messages = await exchange([
            "not json",
            #"{"jsonrpc":"2.0","id":1}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"resources/list"}"#,
        ], count: 3)
        XCTAssertTrue(messages[0]["id"] is NSNull)
        XCTAssertEqual((messages[0]["error"] as? [String: Any])?["code"] as? Int, MCPProtocol.parseError)
        XCTAssertEqual(messages[1]["id"] as? Int, 1)
        XCTAssertEqual((messages[1]["error"] as? [String: Any])?["code"] as? Int, MCPProtocol.invalidRequest)
        XCTAssertEqual(messages[2]["id"] as? Int, 2)
        XCTAssertEqual((messages[2]["error"] as? [String: Any])?["code"] as? Int, MCPProtocol.methodNotFound)
    }

    func testUnserializableResultBecomesInternalError() throws {
        for (id, value) in [(7 as Any, Double.nan), ("a" as Any, Double.infinity)] {
            let data = MCPProtocol.encode(MCPProtocol.response(id: id, result: ["value": value]))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual((object["error"] as? [String: Any])?["code"] as? Int, MCPProtocol.internalError)
            XCTAssertEqual(object["id"] as? NSObject, id as? NSObject)
            XCTAssertNil(object["result"])
        }
        let missing = try XCTUnwrap(JSONSerialization.jsonObject(with: MCPProtocol.internalErrorData(id: nil)) as? [String: Any])
        XCTAssertTrue(missing["id"] is NSNull)
        let valid = MCPProtocol.response(id: 1, result: ["text": "a/b"])
        XCTAssertEqual(MCPProtocol.encode(valid), try JSONSerialization.data(withJSONObject: valid, options: [.withoutEscapingSlashes]))
    }

    func testInitializeNegotiatesVersionAndPingAnswersEmpty() async {
        let messages = await exchange([
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#,
            #"{"jsonrpc":"2.0","id":"p","method":"ping"}"#,
        ], count: 3)
        let accepted = messages[0]["result"] as! [String: Any]
        XCTAssertEqual(accepted["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNotNil((accepted["capabilities"] as? [String: Any])?["tools"])
        XCTAssertEqual((accepted["serverInfo"] as? [String: Any])?["name"] as? String, AppConstants.mcpServerName)
        XCTAssertEqual((messages[1]["result"] as? [String: Any])?["protocolVersion"] as? String, MCPProtocol.supportedVersions[0])
        XCTAssertEqual(messages[2]["id"] as? String, "p")
        XCTAssertEqual((messages[2]["result"] as? [String: Any])?.count, 0)
    }


    func testToolsListDeclaresOrderedEnglishSchemas() async throws {
        let output = await exchangeOutput([#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#], count: 1)
        let tools = (output.all[0]["result"] as! [String: Any])["tools"] as! [[String: Any]]
        XCTAssertEqual(tools.map { $0["name"] as? String }, ["app", "capture", "snapshot", "act", "drag"])
        XCTAssertLessThan(MCPProtocol.toolsListResult().count, 4200)
        XCTAssertFalse(output.raw[0].contains("\"oneOf\""))
        let byName = Dictionary(uniqueKeysWithValues: tools.map { ($0["name"] as! String, $0) })
        for tool in tools {
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
            let properties = try XCTUnwrap(schema["properties"] as? [String: [String: Any]])
            XCTAssertTrue(properties.values.allSatisfy { $0["type"] is String })
        }
        let drag = byName["drag"]!["inputSchema"] as! [String: Any]
        XCTAssertEqual(drag["required"] as? [String], [])
        XCTAssertNil(drag["oneOf"])
        let dragProperties = drag["properties"] as! [String: [String: Any]]
        XCTAssertEqual(dragProperties["path"]?["minLength"] as? Int, 1)
        XCTAssertEqual(dragProperties["step_px"]?["minimum"] as? Int, 2)
        XCTAssertEqual(dragProperties["step_px"]?["maximum"] as? Int, 50)
        XCTAssertEqual(dragProperties["step_px"]?["default"] as? Int, 5)
        XCTAssertEqual(dragProperties["step_delay_ms"]?["minimum"] as? Int, 0)
        XCTAssertEqual(dragProperties["step_delay_ms"]?["maximum"] as? Int, 50)
        XCTAssertEqual(dragProperties["step_delay_ms"]?["default"] as? Int, 3)

        let rect = byName["capture"]!["inputSchema"] as! [String: Any]
        XCTAssertEqual(rect["required"] as? [String], [])
        XCTAssertEqual(rect["additionalProperties"] as? Bool, false)
        let properties = rect["properties"] as! [String: [String: Any]]
        XCTAssertEqual(properties["output"]?["default"] as? String, "image")
        XCTAssertEqual(properties["output"]?["enum"] as? [String], ["image", "text", "both"])
        XCTAssertEqual(properties["detail"]?["enum"] as? [String], ["low", "standard"])
        XCTAssertEqual(properties["include_positions"]?["default"] as? Bool, false)
        XCTAssertEqual(properties["width"]?["minimum"] as? Int, 1)
        XCTAssertNil(properties["width"]?["description"])

        let raw = output.raw[0]
        let section = raw[raw.range(of: #""name":"capture""#)!.lowerBound...]
        let order = ["display_index", "window_id", "x", "y", "width", "height", "reference_detail", "output", "detail", "include_positions"]
        let positions = order.map { section.range(of: "\"\($0)\":{")!.lowerBound }
        XCTAssertEqual(positions, positions.sorted())
    }

    @MainActor
    func testControlModesGateOnlyControlRequests() async {
        let options = MCPCaptureOptions(output: .image, detail: .standard, includePositions: false)
        let reads: [MCPToolRequest] = [
            .listApps, .listWindows, .listDisplays, .captureScreen(displayIndex: 0, options: options),
            .captureRect(displayIndex: 0, x: 0, y: 0, width: 5, height: 5, referenceDetail: .low, options: options),
            .captureWindow(windowID: 1, options: options), .snapshot(target: .frontmost, interactiveOnly: true, maxDepth: 1),
            .find(target: .frontmost, role: "button", text: nil),
        ]
        let controls: [MCPToolRequest] = [
            .openApp(app: "TextEdit", background: true, screenshot: false), .quitApp(app: "TextEdit", screenshot: false),
            .click(target: .ref("@s1:e1"), button: .left, count: 1, screenshot: false),
            .typeText(text: "a", target: nil, screenshot: false), .pressKey(keys: "return", app: nil, screenshot: false),
            .scroll(target: .ref("@s1:e1"), direction: .down, amount: 1, screenshot: false),
            .drag(image: .display(0), reference: .standard, strokes: [], stepDelayMs: 3, screenshot: false),
        ]
        let completed = MCPToolReply.done(message: "ok", png: nil)
        for mode in MCPControlMode.allCases {
            let server = MCPCaptureServer(controlMode: { mode }, run: { _ in completed }, isTrustedPeer: { _ in true })
            for request in reads {
                let result = await server.handle(request)
                XCTAssertEqual(result, completed)
            }
            for request in controls {
                let result = await server.handle(request)
                XCTAssertEqual(result, mode == .off ? .failed(message: AppConstants.mcpDisabledMessage) : completed)
            }
        }
    }

    func testAppActionArguments() throws {
        func request(_ arguments: [String: Any]) throws -> MCPToolRequest {
            try MCPProtocol.toolRequest(params: ["name": "app", "arguments": arguments])
        }
        for (action, expected) in [("windows", MCPToolRequest.listWindows), ("displays", .listDisplays), ("list", .listApps)] {
            XCTAssertEqual(try request(["action": action]), expected)
            for (key, value) in [("app", "Notes" as Any), ("background", false), ("return_screenshot", false)] {
                XCTAssertThrowsError(try request(["action": action, key: value])) {
                    XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpUnexpectedActionArgumentMessage(argument: key, action: action)))
                }
            }
        }
        XCTAssertEqual(try request(["action": "open", "app": "Notes"]), .openApp(app: "Notes", background: true, screenshot: false))
        XCTAssertEqual(try request(["action": "open", "app": "Notes", "background": false, "return_screenshot": true]),
                       .openApp(app: "Notes", background: false, screenshot: true))
        XCTAssertEqual(try request(["action": "quit", "app": "Notes", "return_screenshot": true]), .quitApp(app: "Notes", screenshot: true))
        for arguments: [String: Any] in [[:], ["action": "unknown"], ["action": "open"], ["action": "quit", "app": " "],
                                         ["action": "quit", "app": "Notes", "background": false]] {
            XCTAssertThrowsError(try request(arguments))
        }
    }

    func testAccessibilityToolArguments() throws {
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "snapshot"]),
            .snapshot(target: .frontmost, interactiveOnly: true, maxDepth: AppConstants.mcpSnapshotDefaultDepth)
        )
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "snapshot", "arguments": ["root": "@s2:e5", "max_depth": 99, "interactive_only": false]]),
            .snapshot(target: .ref("@s2:e5"), interactiveOnly: false, maxDepth: AppConstants.mcpSnapshotMaxDepth)
        )
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "snapshot", "arguments": ["app": "Safari", "role": "button"]]),
            .find(target: .app("Safari"), role: "button", text: nil)
        )
        XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "snapshot", "arguments": ["app": "Safari", "window_id": 3]])) {
            XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpTargetConflictMessage))
        }
        XCTAssertEqual(try MCPProtocol.toolRequest(params: ["name": "snapshot", "arguments": ["root": "@s1:e1", "text": "OK"]]),
                       .find(target: .ref("@s1:e1"), role: nil, text: "OK"))
        for (key, value) in [("interactive_only", false as Any), ("max_depth", 1)] {
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "snapshot", "arguments": ["role": "button", key: value]])) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpSnapshotFilterConflictMessage))
            }
        }
    }

    func testAppNamesIncludeBundleFileName() {
        XCTAssertEqual(
            MCPAccessibility.names("com.apple.TextEdit", "文本编辑", URL(fileURLWithPath: "/System/Applications/TextEdit.app")),
            ["com.apple.textedit", "文本编辑", "textedit"]
        )
        XCTAssertEqual(MCPAccessibility.names(nil, "tool", nil), ["tool"])
    }

    func testControlToolArguments() throws {
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "act", "arguments": ["action": "click", "ref": "@s1:e2"]]),
            .click(target: .ref("@s1:e2"), button: .left, count: 1, screenshot: false)
        )
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "act", "arguments": ["action": "click",
                "display_index": 1, "x": 5, "y": 6, "reference_detail": "low", "button": "right", "count": 2, "return_screenshot": true,
            ]]),
            .click(target: .point(image: .display(1), x: 5, y: 6, reference: .low), button: .right, count: 2, screenshot: true)
        )
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "act", "arguments": ["action": "type_text", "text": " hi "]]),
            .typeText(text: " hi ", target: nil, screenshot: false)
        )
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "drag", "arguments": ["display_index": 0, "x": 1, "y": 2, "to_x": 3, "to_y": 4]]),
            .drag(image: .display(0), reference: .standard, strokes: [[MCPDragPoint(x: 1, y: 2), MCPDragPoint(x: 3, y: 4)]],
                  stepDelayMs: 3, screenshot: false)
        )
        XCTAssertEqual(try MCPProtocol.toolRequest(params: ["name": "act", "arguments": ["action": "press_key", "keys": "cmd+s", "app": "Notes"]]),
                       .pressKey(keys: "cmd+s", app: "Notes", screenshot: false))
        XCTAssertEqual(try MCPProtocol.toolRequest(params: ["name": "act", "arguments": ["action": "scroll", "ref": "@s1:e2", "direction": "down"]]),
                       .scroll(target: .ref("@s1:e2"), direction: .down, amount: 3, screenshot: false))
        for (action, key) in [("click", "text"), ("scroll", "app"), ("type_text", "keys"), ("press_key", "count")] {
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "act", "arguments": ["action": action, key: "example"]])) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpUnexpectedActionArgumentMessage(argument: key, action: action)))
            }
        }
        let invalid: [[String: Any]] = [
            ["name": "act", "arguments": ["action": "click", "ref": "@s1:e2", "x": 1]],
            ["name": "act", "arguments": ["action": "click", "display_index": 0, "x": 1]],
            ["name": "act", "arguments": ["action": "click"]],
            ["name": "act", "arguments": ["action": "click", "ref": "@s1:e2", "count": 3]],
            ["name": "act", "arguments": ["action": "scroll", "ref": "@s1:e2"]],
            ["name": "act", "arguments": ["action": "scroll", "ref": "@s1:e2", "direction": "down", "amount": 1001]],
            ["name": "act", "arguments": ["action": "type_text", "text": ""]],
        ]
        for params in invalid {
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: params), "\(params)")
        }
    }

    func testWindowCoordinatesRoundTripAndRejectConflictingTargets() throws {
        func request(_ name: String, _ arguments: [String: Any]) throws -> MCPToolRequest {
            try MCPProtocol.toolRequest(params: ["name": name, "arguments": arguments])
        }
        let location = MCPPointTarget.point(image: .window(42), x: 30, y: 80, reference: .low)
        let point: [String: Any] = ["window_id": 42, "x": 30, "y": 80, "reference_detail": "low"]
        let actions: [([String: String], MCPToolRequest)] = [
            (["action": "click"], .click(target: location, button: .left, count: 1, screenshot: false)),
            (["action": "type_text", "text": "猫"], .typeText(text: "猫", target: location, screenshot: false)),
            (["action": "scroll", "direction": "up"], .scroll(target: location, direction: .up, amount: 3, screenshot: false)),
            (["action": "press_key", "keys": "cmd+s"], .pressKey(keys: "cmd+s", app: nil, target: location, screenshot: false)),
        ]
        for (fields, expected) in actions {
            let args = point.merging(fields) { _, value in value }
            let parsed = try request("act", args)
            XCTAssertEqual(parsed, expected)
            XCTAssertEqual(try JSONDecoder().decode(MCPToolRequest.self, from: JSONEncoder().encode(parsed)), expected)
        }
        let drag = try request("drag", ["window_id": 42, "path": "M1 2L3 4", "reference_detail": "low"])
        XCTAssertEqual(drag, .drag(image: .window(42), reference: .low, strokes: [[.init(x: 1, y: 2), .init(x: 3, y: 4)]],
                                   stepDelayMs: 3, screenshot: false))
        for extra: [String: Any] in [["display_index": 0], ["ref": "@s1:e1"], ["window_id": 0], ["window_id": UInt64(UInt32.max) + 1]] {
            var args = point.merging(extra) { _, value in value }
            args["action"] = "click"
            XCTAssertThrowsError(try request("act", args))
        }
        XCTAssertThrowsError(try request("drag", ["window_id": 42, "display_index": 0, "path": "M1 2L3 4"]))
        XCTAssertThrowsError(try request("act", ["action": "press_key", "keys": "a", "ref": "@s1:e1", "app": "Notes"]))
    }

    func testInputRoutesForNativeWebAndMenuActions() {
        XCTAssertEqual(MCPInputRoute.click(canPress: true, region: .web, supportsWindow: false), .accessibility)
        XCTAssertEqual(MCPInputRoute.click(canPress: false, region: .web, supportsWindow: true), .foreground)
        XCTAssertEqual(MCPInputRoute.click(canPress: false, region: .native, supportsWindow: true), .process)
        XCTAssertEqual(MCPInputRoute.click(canPress: false, region: .native, supportsWindow: false), .foreground)
        XCTAssertEqual(MCPInputRoute.drag(web: false, crossApplication: false, supportsWindow: true), .process)
        XCTAssertEqual(MCPInputRoute.drag(web: true, crossApplication: false, supportsWindow: true), .foreground)
        XCTAssertEqual(MCPInputRoute.drag(web: false, crossApplication: true, supportsWindow: true), .foreground)
        XCTAssertEqual(MCPInputRoute.drag(web: false, crossApplication: false, supportsWindow: false), .foreground)
        XCTAssertEqual(MCPInputRoute.key(command: false, matchingMenu: false), .process)
        XCTAssertEqual(MCPInputRoute.key(command: true, matchingMenu: false), .foreground)
        XCTAssertEqual(MCPInputRoute.key(command: true, matchingMenu: true), .menu)
    }

    @MainActor
    func testUnicodeDeliveryKeepsSupplementaryCharactersTogetherAtChunkBoundary() {
        let prefix = String(repeating: "a", count: AppConstants.mcpUnicodeChunkLength - 1)
        let events = MCPControl.unicodeEvents(prefix + "🐈b")
        XCTAssertEqual(events.map(\.type), [.keyDown, .keyUp, .keyDown, .keyUp])
        let chunks = events.map { event in
            var buffer = [UniChar](repeating: 0, count: AppConstants.mcpUnicodeChunkLength)
            var length = 0
            event.keyboardGetUnicodeString(maxStringLength: buffer.count, actualStringLength: &length, unicodeString: &buffer)
            return String(decoding: buffer.prefix(length), as: UTF16.self)
        }
        XCTAssertEqual(chunks, [prefix, prefix, "🐈b", "🐈b"])
    }

    @MainActor
    func testRetinaWindowUsesTheSameSourceAndReferenceImageGeometry() {
        let display = MCPToolRunner.Display(
            info: MCPDisplayInfo(displayIndex: 0, standardWidth: 1000, standardHeight: 700, lowWidth: 400, lowHeight: 280),
            bounds: CGRect(x: -1000, y: 40, width: 1000, height: 700), pixelWidth: 2000, pixelHeight: 1400
        )
        let bounds = CGRect(x: -900, y: 70, width: 700, height: 400)
        XCTAssertEqual(MCPToolRunner.windowPixelSize(bounds: bounds, displays: [display]), CGSize(width: 1400, height: 800))
        for detail in MCPDetail.allCases {
            let fitted = MCPImageOutput.fitted(width: 1400, height: 800, detail: detail)
            let size = MCPToolRunner.windowPixelSize(bounds: bounds, displays: [display], detail: detail)
            XCTAssertEqual(size, CGSize(width: fitted.width, height: fitted.height))
            XCTAssertNil(MCPToolRunner.globalPoint(x: size.width, y: 0, imageSize: size, bounds: bounds))
        }
    }

    func testWebHitClassificationRetriesOnlyAnEmptyGroup() {
        let cases: [(String?, Bool, MCPHitRegion, Bool, Bool)] = [
            (TextSelectionContext.webRole, false, .web, false, true),
            (kAXGroupRole, false, .emptyGroup, true, true),
            (kAXGroupRole, true, .native, false, false),
            (kAXButtonRole, false, .native, false, false),
            (nil, false, .unknown, false, false),
        ]
        for (role, hasChildren, expected, retry, web) in cases {
            let region = MCPHitRegion.classify(role: role, hasChildren: hasChildren)
            XCTAssertEqual(region, expected)
            XCTAssertEqual(region.needsRetry, retry)
            XCTAssertEqual(region.usesWebInput, web)
        }
        let pending = MCPHitRegion.classify(role: kAXGroupRole, hasChildren: false)
        XCTAssertEqual(MCPInputRoute.drag(web: pending.usesWebInput, crossApplication: false, supportsWindow: true), .foreground)
        XCTAssertEqual(MCPInputRoute.click(canPress: true, region: pending, supportsWindow: true), .foreground)
    }

    @MainActor
    func testWindowListReportsFullStandardWindowCaptureDimensions() throws {
        let display = MCPToolRunner.Display(
            info: MCPDisplayInfo(displayIndex: 2, standardWidth: 910, standardHeight: 728, lowWidth: 444, lowHeight: 356),
            bounds: CGRect(x: 0, y: 0, width: 1000, height: 800), pixelWidth: 2000, pixelHeight: 1600
        )
        for (frame, originX) in [(CGRect(x: 100, y: 100, width: 500, height: 400), 91),
                                 (CGRect(x: 800, y: 100, width: 500, height: 400), 728),
                                 (CGRect(x: 0, y: 0, width: 2000, height: 1000), 0)] {
            let info = try XCTUnwrap(MCPToolRunner.windowInfo(id: 42, frame: frame, app: "Test", title: "", displays: [display]))
            let captured = MCPImageOutput.fitted(width: Int(frame.width) * 2, height: Int(frame.height) * 2, detail: .standard)
            XCTAssertEqual(info.displayIndex, 2)
            XCTAssertEqual(info.x, originX)
            XCTAssertEqual(info.width, captured.width)
            XCTAssertEqual(info.height, captured.height)
        }
    }

    func testMenuShortcutsMatchAXModifiersAndRejectForbiddenCommands() throws {
        let saveAs = try XCTUnwrap(MCPKeyCombo("cmd+shift+s"))
        let shift = AXMenuItemModifiers.shift.rawValue
        XCTAssertTrue(MCPMenuShortcut(character: "S", virtualKey: nil, modifiers: shift).matches(saveAs))
        XCTAssertTrue(MCPMenuShortcut(character: nil, virtualKey: kVK_ANSI_S, modifiers: shift).matches(saveAs))
        XCTAssertFalse(MCPMenuShortcut(character: "S", virtualKey: nil, modifiers: 0).matches(saveAs))
        XCTAssertFalse(MCPMenuShortcut(character: "S", virtualKey: nil, modifiers: nil).matches(saveAs))
        XCTAssertFalse(MCPMenuShortcut(character: "S", virtualKey: nil, modifiers: AXMenuItemModifiers([.noCommand, .shift]).rawValue).matches(saveAs))
        XCTAssertFalse(MCPMenuShortcut(character: nil, virtualKey: -1, modifiers: shift).matches(saveAs))
        XCTAssertEqual(MCPMenuShortcut(character: "Q", virtualKey: nil, modifiers: 0).forbiddenKeys, "cmd+q")
        XCTAssertEqual(MCPMenuShortcut(character: nil, virtualKey: kVK_Escape, modifiers: AXMenuItemModifiers.option.rawValue).forbiddenKeys, "cmd+opt+esc")
        XCTAssertNil(MCPMenuShortcut(character: "q", virtualKey: nil, modifiers: AXMenuItemModifiers.noCommand.rawValue).forbiddenKeys)
    }

    func testDragParsesSampledStrokesAndPreservesThemAcrossHelperTransport() throws {
        func request(_ fields: [String: Any]) throws -> MCPToolRequest {
            try MCPProtocol.toolRequest(params: ["name": "drag", "arguments": fields])
        }
        let path = "M1.5 2.25h4 M8 9v2"
        let line = try request(["display_index": 0, "x": 0, "y": 0, "to_x": 12, "to_y": 0])
        guard case .drag(_, _, let straight, _, _) = line else { return XCTFail("Expected a drag") }
        XCTAssertEqual(straight.count, 1)
        XCTAssertGreaterThan(straight[0].count, 2)
        XCTAssertEqual(straight[0].first, MCPDragPoint(x: 0, y: 0))
        XCTAssertEqual(straight[0].last, MCPDragPoint(x: 12, y: 0))
        let curves = try request([
            "display_index": 1, "path": path, "reference_detail": "low", "step_px": 2, "step_delay_ms": 0, "return_screenshot": true,
        ])
        XCTAssertEqual(curves, .drag(
            image: .display(1), reference: .low,
            strokes: [[MCPDragPoint(x: 1.5, y: 2.25), MCPDragPoint(x: 3.5, y: 2.25), MCPDragPoint(x: 5.5, y: 2.25)],
                      [MCPDragPoint(x: 8, y: 9), MCPDragPoint(x: 8, y: 11)]],
            stepDelayMs: 0, screenshot: true
        ))
        XCTAssertEqual(try JSONDecoder().decode(MCPToolRequest.self, from: JSONEncoder().encode(curves)), curves)
        XCTAssertNoThrow(try request(["display_index": 0, "path": path, "step_px": 50, "step_delay_ms": 50]))
    }

    func testDragRejectsInvalidModesLimitsAndOptionsBeforeExecution() {
        let path = "M0 0L10 20"
        let invalid: [[String: Any]] = [
            ["display_index": 0], ["path": path], ["display_index": 0, "x": 0, "y": 0, "to_x": 5],
            ["display_index": 0, "x": -1, "y": 0, "to_x": 5, "to_y": 6],
            ["display_index": 0, "path": path, "x": 0, "y": 0, "to_x": 1, "to_y": 2],
            ["display_index": 0, "path": ""], ["display_index": 0, "path": 3], ["display_index": 0, "path": "M0 0L 3"],
            ["display_index": 0, "path": "M0 0 M1 1L3 4"], ["display_index": 0, "path": "M0 0L20000 0"],
            ["display_index": 0, "path": String(repeating: "M0 0L1 1", count: 65)],
            ["display_index": 0, "path": path, "step_px": 1], ["display_index": 0, "path": path, "step_px": 51],
            ["display_index": 0, "path": path, "step_px": 2.5], ["display_index": 0, "path": path, "step_delay_ms": false],
            ["display_index": 0, "path": path, "step_delay_ms": -1], ["display_index": 0, "path": path, "step_delay_ms": 51],
        ] + ["x", "y", "to_x", "to_y"].map { ["display_index": 0, "path": path, $0: 0] }
        for fields in invalid {
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "drag", "arguments": fields])) {
                guard case MCPRequestError.invalidArgument = $0 else { return XCTFail("Unexpected error: \($0)") }
            }
        }
    }

    func testDragReportsMissingGeometryBeforeValidatingIndividualCoordinates() {
        let coordinates = ["x": 0, "y": 0, "to_x": 1, "to_y": 1]
        for field in coordinates.keys {
            var arguments = coordinates
            arguments.removeValue(forKey: field)
            arguments["display_index"] = 0
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "drag", "arguments": arguments])) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpDragTargetMessage))
            }
        }
        for value in [-1.0, 0.5] {
            let arguments: [String: Any] = ["display_index": 0, "x": 0, "y": 0, "to_x": value, "to_y": 1]
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "drag", "arguments": arguments])) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument("to_x must be an integer ≥ 0"))
            }
        }
        for (path, offset) in [("", 0), ("  L0 0", 2)] {
            let arguments: [String: Any] = ["display_index": 0, "path": path]
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "drag", "arguments": arguments])) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpDragStartMessage(at: offset)))
            }
        }
    }

    @MainActor
    func testDragOutOfRangeReportsBothReferenceImageBounds() {
        let display = MCPToolRunner.Display(
            info: MCPDisplayInfo(displayIndex: 1, standardWidth: 800, standardHeight: 600, lowWidth: 400, lowHeight: 300),
            bounds: CGRect(x: 0, y: 0, width: 800, height: 600), pixelWidth: 1600, pixelHeight: 1200
        )
        for (detail, point, bounds) in [
            (MCPDetail.standard, MCPDragPoint(x: 800, y: 0), "valid x: 0..<800, y: 0..<600"),
            (.low, MCPDragPoint(x: 0, y: 300), "valid x: 0..<400, y: 0..<300"),
        ] {
            XCTAssertThrowsError(try MCPControl.dragPoint(point, reference: detail, display: display)) {
                XCTAssertTrue(($0 as? MCPFailure)?.message.contains(bounds) == true)
            }
        }
    }

    func testDragFailureReportsCompletedStrokesOnlyForMultipleStrokes() {
        for reason in [AppConstants.mcpCancelledMessage, AppConstants.mcpInterruptedMessage, AppConstants.mcpEventFailedMessage,
                       AppConstants.mcpDeniedMessage("Canvas"), AppConstants.mcpNoWindowAtPointMessage] {
            XCTAssertEqual(AppConstants.mcpDragFailureMessage(reason, completed: 0, total: 1), reason)
            XCTAssertEqual(AppConstants.mcpDragFailureMessage(reason, completed: 1, total: 3), reason + " (completed 1/3 strokes)")
        }
    }

    @MainActor
    func testWindowCapturePixelsMapToWindowBoundsOnAnOffsetDisplay() {
        let image = CGSize(width: 400, height: 200)
        let bounds = CGRect(x: -900, y: 80, width: 600, height: 300)
        XCTAssertEqual(MCPToolRunner.globalPoint(x: 0, y: 0, imageSize: image, bounds: bounds), CGPoint(x: -899.25, y: 80.75))
        XCTAssertEqual(MCPToolRunner.globalPoint(x: 399, y: 199, imageSize: image, bounds: bounds), CGPoint(x: -300.75, y: 379.25))
        XCTAssertEqual(MCPToolRunner.globalPoint(x: 399.9, y: 199.9, imageSize: image, bounds: bounds),
                       CGPoint(x: bounds.maxX.nextDown, y: bounds.maxY.nextDown))
        XCTAssertNil(MCPToolRunner.globalPoint(x: 400, y: 199, imageSize: image, bounds: bounds))
        XCTAssertNil(MCPToolRunner.globalPoint(x: 399, y: 200, imageSize: image, bounds: bounds))
    }

    @MainActor
    func testPreviewHeadingOmitsSeparatorUntilWindowHasTitle() {
        XCTAssertEqual(MCPPreview.heading(appName: "文本编辑", windowTitle: nil), "文本编辑")
        XCTAssertEqual(MCPPreview.heading(appName: "文本编辑", windowTitle: ""), "文本编辑")
        XCTAssertEqual(MCPPreview.heading(appName: "文本编辑", windowTitle: "草稿"), "文本编辑 · 草稿")
    }

    @MainActor
    func testPreviewWidthClampsAndPictureKeepsWindowAspect() {
        let screen = CGSize(width: 1440, height: 900)
        for (requested, expected): (CGFloat, CGFloat) in [(180, 240), (320, 320), (900, 640)] {
            let size = MCPPreview.compactSize(width: requested, aspect: 2, visible: screen)
            XCTAssertEqual(size, CGSize(width: expected, height: 36 + 8 + expected / 2))
        }
        let limited = MCPPreview.compactSize(width: 640, aspect: 0.5, visible: CGSize(width: 800, height: 644))
        XCTAssertEqual(limited, CGSize(width: 300, height: 644))
    }

    @MainActor
    func testPreviewDistinguishesClosedMinimizedAndTemporarilyUnreadableWindows() {
        XCTAssertEqual(MCPPreview.targetState(axResult: .invalidUIElement, minimized: false, windowExists: true), .closed)
        XCTAssertEqual(MCPPreview.targetState(axResult: .success, minimized: true, windowExists: false), .minimized)
        XCTAssertEqual(MCPPreview.targetState(axResult: .success, minimized: false, windowExists: false), .closed)
        XCTAssertEqual(MCPPreview.targetState(axResult: .cannotComplete, minimized: false, windowExists: true), .available)
        XCTAssertEqual(MCPPreview.targetState(axResult: nil, minimized: false, windowExists: false), .closed)
        XCTAssertEqual(MCPPreview.targetState(axResult: nil, minimized: false, windowExists: true), .available)
    }

    @MainActor
    func testMissingWindowDismissesFullPreviewAndNextTargetReopensCompact() async throws {
        try WindowTests.require()
        guard ScreenCaptureService.isAuthorized() else {
            throw XCTSkip("测试进程没有屏幕录制授权，无法列出可预览的外部窗口。")
        }
        let windows = try await ScreenCaptureService.visibleWindows()
        guard let window = windows.first(where: { window in
            guard let owner = window.owningApplication else { return false }
            return !MCPAccessibility.isBlocked(pid: owner.processID, bundleID: owner.bundleIdentifier)
        }), let pid = window.owningApplication?.processID, let app = NSRunningApplication(processIdentifier: pid) else {
            throw XCTSkip("需要一个可预览的外部窗口")
        }
        let preview = MCPPreview()
        defer { preview.close() }
        let panelID = try XCTUnwrap(preview.windowIDs.first)
        let panel = try XCTUnwrap(NSApp.window(withWindowNumber: Int(panelID)))
        func waitUntil(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !condition(), .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(condition())
        }
        preview.select(app: app, window: nil, number: window.windowID, action: nil)
        try await waitUntil { panel.isVisible }
        preview.toggleFull()
        let shadeID = try XCTUnwrap(preview.windowIDs.first { $0 != panelID })
        let shade = try XCTUnwrap(NSApp.window(withWindowNumber: Int(shadeID)))
        XCTAssertTrue(shade.isVisible)

        preview.setBorrowed(true)
        preview.select(app: app, window: nil, number: kCGNullWindowID, action: nil)
        preview.setBorrowed(false)
        try await waitUntil { !preview.full }
        XCTAssertFalse(shade.isVisible)
        XCTAssertFalse(panel.isVisible)

        preview.select(app: app, window: nil, number: window.windowID, action: nil)
        try await waitUntil { panel.isVisible }
        XCTAssertFalse(preview.full)
    }

    @MainActor
    func testAccessibilityReplacementUsesUTF16SelectionAndRejectsOutdatedRange() {
        XCTAssertEqual(MCPControl.replacementValue("a🐈c", range: CFRange(location: 1, length: 2), text: "猫"), "a猫c")
        XCTAssertEqual(MCPControl.replacementValue("ab", range: CFRange(location: 2, length: 0), text: "ab"), "abab")
        XCTAssertNil(MCPControl.replacementValue("ab", range: CFRange(location: 2, length: 1), text: "x"))
    }

    func testKeyComboParsingAndForbiddenShortcuts() throws {
        let save = try XCTUnwrap(MCPKeyCombo("Cmd+Shift+S"))
        XCTAssertEqual(save.keyCode, CGKeyCode(kVK_ANSI_S))
        XCTAssertEqual(save.flags, [.maskCommand, .maskShift])
        XCTAssertEqual(MCPKeyCombo("f5")?.keyCode, CGKeyCode(kVK_F5))
        XCTAssertEqual(MCPKeyCombo("return")?.flags, [])
        for forbidden in ["cmd+q", "cmd+shift+q", "ctrl+cmd+q", "cmd+opt+esc"] {
            XCTAssertTrue(try XCTUnwrap(MCPKeyCombo(forbidden)).isForbidden, forbidden)
        }
        for allowed in ["q", "esc", "opt+esc", "cmd+w"] {
            XCTAssertFalse(try XCTUnwrap(MCPKeyCombo(allowed)).isForbidden, allowed)
        }
        for invalid in ["cmd", "a+b", "cmd+hyper", ""] {
            XCTAssertNil(MCPKeyCombo(invalid), invalid)
        }
        XCTAssertTrue(save.events().allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == AppConstants.syntheticEventTag })
    }

    func testKeyComboReleaseCarriesNoModifiers() throws {
        let events = try XCTUnwrap(MCPKeyCombo("cmd+shift+s")).events()
        XCTAssertEqual(events.map(\.type), [.keyDown, .keyUp])
        let modifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        XCTAssertEqual(events.first?.flags.intersection(modifiers), [.maskCommand, .maskShift])
        XCTAssertEqual(events.last?.flags.intersection(modifiers), [])
    }

    func testSelectionCommandKeyReleaseCarriesNoModifiers() {
        let events = AccessibilitySelection.commandKeyEvents(CGKeyCode(kVK_ANSI_C))
        XCTAssertEqual(events.map(\.type), [.keyDown, .keyUp])
        XCTAssertEqual(events.map { $0.flags.contains(.maskCommand) }, [true, false])
        XCTAssertTrue(events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == AppConstants.syntheticEventTag })
    }

    func testControlSessionLimits() {
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(MCPControlLimits.expired(startedAt: start, lastActionAt: start, now: start.addingTimeInterval(299)))
        XCTAssertTrue(MCPControlLimits.expired(startedAt: start, lastActionAt: start, now: start.addingTimeInterval(300)))
        let active = start.addingTimeInterval(1500)
        XCTAssertFalse(MCPControlLimits.expired(startedAt: start, lastActionAt: active, now: start.addingTimeInterval(1799)))
        XCTAssertTrue(MCPControlLimits.expired(startedAt: start, lastActionAt: active, now: start.addingTimeInterval(1800)))
    }

    @MainActor
    func testGlobalPointMapsImagePixelsToScreenPoints() {
        let left = MCPToolRunner.Display(
            info: MCPDisplayInfo(displayIndex: 1, standardWidth: 500, standardHeight: 500, lowWidth: 250, lowHeight: 250),
            bounds: CGRect(x: -1000, y: 0, width: 1000, height: 1000), pixelWidth: 1000, pixelHeight: 1000
        )
        XCTAssertEqual(MCPToolRunner.globalPoint(x: 0, y: 0, reference: .standard, display: left), CGPoint(x: -999, y: 1))
        XCTAssertEqual(MCPToolRunner.globalPoint(x: 249, y: 0, reference: .low, display: left), CGPoint(x: -2, y: 2))
        XCTAssertEqual(MCPToolRunner.globalPoint(x: 0.25, y: 3.75, reference: .standard, display: left), CGPoint(x: -998.5, y: 8.5))
        XCTAssertNotNil(MCPToolRunner.globalPoint(x: 249.99, y: 249.99, reference: .low, display: left))
        XCTAssertNil(MCPToolRunner.globalPoint(x: -0.01, y: 0, reference: .standard, display: left))
        XCTAssertNil(MCPToolRunner.globalPoint(x: 0, y: -1, reference: .standard, display: left))
        XCTAssertNil(MCPToolRunner.globalPoint(x: .nan, y: 0, reference: .standard, display: left))
        XCTAssertNil(MCPToolRunner.globalPoint(x: 500, y: 0, reference: .standard, display: left))
        XCTAssertNil(MCPToolRunner.globalPoint(x: 0, y: 250, reference: .low, display: left))
    }

    func testDoneReplyBecomesTextThenImage() {
        let plain = MCPProtocol.toolResult(.done(message: "Clicked.", png: nil))["content"] as! [[String: Any]]
        XCTAssertEqual(plain.count, 1)
        XCTAssertEqual(plain[0]["text"] as? String, "Clicked.")
        let shot = MCPProtocol.toolResult(.done(message: "Clicked.", png: Data([1, 2])))["content"] as! [[String: Any]]
        XCTAssertEqual(shot.map { $0["type"] as? String }, ["text", "image"])
    }

    func testElementsReplyBecomesTable() {
        let items = [
            MCPElementInfo(ref: "@s1:e1", depth: 0, role: "button", name: "Send\tNow", value: "", enabled: true,
                           displayIndex: 0, x: 10, y: 20, width: 30, height: 40),
            MCPElementInfo(ref: "@s1:e2", depth: 1, role: "textfield", name: "Search", value: "abc", enabled: false,
                           displayIndex: nil, x: 0, y: 0, width: 0, height: 0),
        ]
        let text = MCPProtocol.toolResult(.elements(snapshot: "@s1", complete: false, items: items))["content"] as! [[String: Any]]
        let lines = (text[0]["text"] as! String).components(separatedBy: "\n")
        XCTAssertTrue(lines[0].hasPrefix("snapshot @s1 incomplete"))
        XCTAssertEqual(lines[2], "@s1:e1\t0\tbutton\tSend Now\t\ttrue\t0\t10\t20\t30\t40")
        XCTAssertEqual(lines[3], "@s1:e2\t1\ttextfield\tSearch\tabc\tfalse\t\t\t\t\t")
    }

    @MainActor
    func testStandardRectMapsGlobalPointsToDisplayImage() {
        let main = MCPToolRunner.Display(
            info: MCPDisplayInfo(displayIndex: 0, standardWidth: 1000, standardHeight: 500, lowWidth: 500, lowHeight: 250),
            bounds: CGRect(x: 0, y: 0, width: 2000, height: 1000), pixelWidth: 4000, pixelHeight: 2000
        )
        let left = MCPToolRunner.Display(
            info: MCPDisplayInfo(displayIndex: 1, standardWidth: 500, standardHeight: 500, lowWidth: 250, lowHeight: 250),
            bounds: CGRect(x: -1000, y: 0, width: 1000, height: 1000), pixelWidth: 1000, pixelHeight: 1000
        )
        let displays = [main, left]
        XCTAssertTrue(MCPToolRunner.standardRect(CGRect(x: 200, y: 100, width: 400, height: 200), displays: displays)!
            == (0, 100, 50, 200, 100))
        XCTAssertTrue(MCPToolRunner.standardRect(CGRect(x: -900, y: 900, width: 200, height: 400), displays: displays)!
            == (1, 50, 450, 100, 50))
        XCTAssertNil(MCPToolRunner.standardRect(CGRect(x: 5000, y: 0, width: 10, height: 10), displays: displays))
    }

    func testToolRequestConversionAndArgumentBounds() throws {
        let defaults = MCPCaptureOptions(output: .image, detail: .standard, includePositions: false)
        XCTAssertEqual(try MCPProtocol.toolRequest(params: ["name": "capture"]), .captureScreen(displayIndex: 0, options: defaults))
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "capture", "arguments": [
                "display_index": 1, "x": 0, "y": 0, "width": 1, "height": 1,
                "reference_detail": "low", "output": "text", "detail": "low", "include_positions": true,
            ]]),
            .captureRect(
                displayIndex: 1, x: 0, y: 0, width: 1, height: 1, referenceDetail: .low,
                options: MCPCaptureOptions(output: .text, detail: .low, includePositions: true)
            )
        )
        XCTAssertEqual(
            try MCPProtocol.toolRequest(params: ["name": "capture", "arguments": ["window_id": Int(UInt32.max)]]),
            .captureWindow(windowID: UInt32.max, options: defaults)
        )
        let invalid: [([String: Any], String)] = [
            (["display_index": -1], "display_index must be an integer ≥ 0"),
            (["display_index": true], "display_index must be an integer ≥ 0"),
            (["display_index": 1.5], "display_index must be an integer ≥ 0"),
            (["output": "pdf"], "output must be one of image, text, both"),
            (["detail": "high"], "detail must be one of low, standard"),
            (["include_positions": 1], "include_positions must be a boolean"),
            (["display": 0], "Unknown argument: display"),
            (["window_id": 1, "display_index": 0], AppConstants.mcpCaptureTargetConflictMessage),
            (["window_id": 1, "x": 0], AppConstants.mcpCaptureTargetConflictMessage),
            (["window_id": 1, "reference_detail": "low"], AppConstants.mcpCaptureTargetConflictMessage),
            (["display_index": 0, "reference_detail": "low"], AppConstants.mcpCaptureReferenceDetailMessage),
            (["x": 0, "y": 0, "width": 10, "height": 10], AppConstants.mcpCaptureRectRequiredMessage),
        ]
        for (arguments, message) in invalid {
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "capture", "arguments": arguments])) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(message))
            }
        }
        let rectBase: [String: Any] = ["display_index": 0, "x": 0, "y": 0, "width": 10, "height": 10]
        for (key, value) in [("width", 0), ("height", 0), ("x", -1)] as [(String, Any)] {
            var arguments = rectBase
            arguments[key] = value
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "capture", "arguments": arguments]), key)
        }
        var missing = rectBase
        missing["height"] = nil
        XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "capture", "arguments": missing])) {
            XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpCaptureRectRequiredMessage))
        }
        for id in [0, Int(UInt32.max) + 1] {
            XCTAssertThrowsError(try MCPProtocol.toolRequest(params: ["name": "capture", "arguments": ["window_id": id]]))
        }
    }

    func testInvalidToolCallsReturnErrorsWithoutApp() async {
        let messages = await exchange([
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"capture_region"}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"capture","arguments":{"output":"pdf"}}}"#,
        ], count: 2)
        XCTAssertEqual((messages[0]["error"] as? [String: Any])?["code"] as? Int, MCPProtocol.invalidParams)
        XCTAssertTrue(toolResult(messages[1]).isError)
        XCTAssertEqual(toolResult(messages[1]).content.first?["text"] as? String, "output must be one of image, text, both")
    }

    func testAppNotRunningReturnsToolError() async throws {
        let call = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"app","arguments":{"action":"displays"}}}"#
        let missing = await exchange([call], count: 1)
        XCTAssertEqual(toolResult(missing[0]).content.first?["text"] as? String, AppConstants.mcpNotRunningMessage)
        XCTAssertTrue(toolResult(missing[0]).isError)

        close(try MCPSocket.listen(path: socketPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: socketPath))
        let stale = await exchange([call], count: 1)
        XCTAssertEqual(toolResult(stale[0]).content.first?["text"] as? String, AppConstants.mcpNotRunningMessage)
    }

    @MainActor
    func testUntrustedPeerIsRefusedBeforeExecution() async {
        var executed = false
        let server = MCPCaptureServer(controlMode: { .ask }, run: { _ in
            executed = true
            return .displays([])
        }, isTrustedPeer: MCPPeer.isTrustedHelper)
        server.start(path: socketPath)
        self.server = server
        let messages = await exchange([#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"app","arguments":{"action":"displays"}}}"#], count: 1)
        XCTAssertTrue(toolResult(messages[0]).isError)
        XCTAssertEqual(toolResult(messages[0]).content.first?["text"] as? String, AppConstants.mcpUntrustedPeerMessage)
        XCTAssertFalse(executed)
    }

    func testSyntheticEventMarkIsReadableFromNSEvent() throws {
        let marked = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        SyntheticEvent.mark(marked)
        let plain = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        XCTAssertTrue(SyntheticEvent.isMarked(try XCTUnwrap(NSEvent(cgEvent: marked))))
        XCTAssertFalse(SyntheticEvent.isMarked(try XCTUnwrap(NSEvent(cgEvent: plain))))
    }

    @MainActor
    func testRequestsReachAppAndRepliesBecomeContent() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        var received: [MCPToolRequest] = []
        startServer { request in
            received.append(request)
            switch request {
            case .listDisplays:
                return .displays([MCPDisplayInfo(displayIndex: 0, standardWidth: 1372, standardHeight: 891, lowWidth: 784, lowHeight: 509)])
            case .listWindows:
                return .windows([MCPWindowInfo(windowID: 42, displayIndex: 0, x: 0, y: 17, width: 686, height: 400, app: "Safari", title: "A\tB\nC")])
            default:
                return .image(png: png, markdown: "# Title")
            }
        }
        let displays = await exchange([#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"app","arguments":{"action":"displays"}}}"#], count: 1)
        let windows = await exchange([#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"app","arguments":{"action":"windows"}}}"#], count: 1)
        let capture = await exchange([
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"capture","arguments":{"display_index":0,"x":10,"y":20,"width":30,"height":40,"output":"both"}}}"#,
        ], count: 1)

        XCTAssertEqual(received.last, .captureRect(
            displayIndex: 0, x: 10, y: 20, width: 30, height: 40, referenceDetail: .standard,
            options: MCPCaptureOptions(output: .both, detail: .standard, includePositions: false)
        ))
        XCTAssertEqual(
            toolResult(displays[0]).content.first?["text"] as? String,
            "display_index\tstandard_image_width\tstandard_image_height\tlow_image_width\tlow_image_height\n0\t1372\t891\t784\t509"
        )
        XCTAssertEqual(
            toolResult(windows[0]).content.first?["text"] as? String,
            "window_id\tdisplay_index\tx\ty\twidth\theight\tapp\ttitle\n42\t0\t0\t17\t686\t400\tSafari\tA B C"
        )
        let result = toolResult(capture[0])
        XCTAssertFalse(result.isError)
        XCTAssertEqual(result.content.count, 2)
        XCTAssertEqual(result.content[0]["type"] as? String, "image")
        XCTAssertEqual(result.content[0]["mimeType"] as? String, "image/png")
        XCTAssertEqual(result.content[0]["data"] as? String, png.base64EncodedString())
        XCTAssertEqual(result.content[1]["text"] as? String, "# Title")
    }

    @MainActor
    func testCancelNotificationCancelsAppTaskWithoutResponse() async {
        let started = expectation(description: "App 开始执行")
        let cancelled = expectation(description: "App 任务被取消")
        startServer { _ in
            started.fulfill()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    Task { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }; continuation.resume() }
                }
            } onCancel: {
                cancelled.fulfill()
            }
            return .displays([])
        }
        let output = Output()
        let session = MCPHelperSession(socketPath: socketPath, version: "test") { output.append($0) }
        session.receive(Data(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"app","arguments":{"action":"windows"}}}"#.utf8))
        await fulfillment(of: [started], timeout: 5)
        session.receive(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#.utf8))
        await fulfillment(of: [cancelled], timeout: 5)

        let silent = expectation(description: "取消后不响应")
        silent.isInverted = true
        output.expectation = silent
        output.expectedCount = 1
        await fulfillment(of: [silent], timeout: 0.5)
        XCTAssertTrue(output.all.isEmpty)
    }

    func testListenUsesOwnerOnlyPermissionAndRefusesSecondServer() throws {
        let fd = try MCPSocket.listen(path: socketPath)
        defer { close(fd) }
        let attributes = try FileManager.default.attributesOfItem(atPath: socketPath)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertThrowsError(try MCPSocket.listen(path: socketPath)) {
            XCTAssertEqual($0 as? MCPSocketError, .alreadyServing)
        }
    }

    func testReadLineRejectsLinesExceedingMaxLineBytes() throws {
        var pair: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        let reader = pair[0]
        let writer = pair[1]
        defer { close(reader) }
        DispatchQueue.global().async {
            let chunk = [UInt8](repeating: 0x41, count: 64 * 1024)
            var remaining = MCPSocket.maxLineBytes + 1
            chunk.withUnsafeBufferPointer { buffer in
                while remaining > 0 {
                    let count = min(remaining, chunk.count)
                    let written = Darwin.write(writer, buffer.baseAddress, count)
                    if written <= 0 { break }
                    remaining -= written
                }
            }
            close(writer)
        }
        XCTAssertThrowsError(try MCPSocket.readLine(from: reader)) {
            XCTAssertEqual($0 as? MCPSocketError, .lineTooLong)
        }
    }

    @MainActor
    func testMCPAccessibilityBlocksExcludedAppsAndSelf() throws {
        let saved = AppPreferences.store.object(forKey: AppConstants.preferencesKey)
        defer {
            if let saved {
                AppPreferences.store.set(saved, forKey: AppConstants.preferencesKey)
            } else {
                AppPreferences.store.removeObject(forKey: AppConstants.preferencesKey)
            }
        }
        var prefs = AppPreferences.current
        prefs[AppConstants.excludedAppsKey] = ["com.example.Excluded": "Excluded"]
        AppPreferences.store.set(prefs, forKey: AppConstants.preferencesKey)

        let systemBlocked = try XCTUnwrap(AppConstants.controlBlockedBundleIDs.first)
        XCTAssertTrue(MCPAccessibility.isBlocked(pid: ProcessInfo.processInfo.processIdentifier, bundleID: "com.example.Safe"))
        XCTAssertTrue(MCPAccessibility.isBlocked(pid: 99999, bundleID: systemBlocked))
        XCTAssertTrue(MCPAccessibility.isBlocked(pid: 99999, bundleID: "com.example.Excluded"))
        XCTAssertFalse(MCPAccessibility.isBlocked(pid: 99999, bundleID: "com.example.Allowed"))
        XCTAssertTrue(MCPAccessibility.isBlockedBundleID(try XCTUnwrap(Bundle.main.bundleIdentifier)))
        XCTAssertTrue(MCPAccessibility.isBlockedBundleID("com.example.Excluded"))
        XCTAssertFalse(MCPAccessibility.isBlockedBundleID(nil))
        for id in ["com.apple.finder", "com.apple.dock", "com.apple.systemuiserver", "com.apple.loginwindow", "com.apple.WindowServer", systemBlocked, "com.example.Excluded"] {
            XCTAssertTrue(MCPAccessibility.isQuitBlocked(bundleID: id), id)
        }
        XCTAssertFalse(MCPAccessibility.isQuitBlocked(bundleID: "com.example.Allowed"))
    }

    @MainActor
    func testRegularBundleDistinguishesMenuBarAndBackgroundApps() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for (index, flags) in [[:], ["LSUIElement": false], ["LSUIElement": true], ["LSBackgroundOnly": true]].enumerated() {
            let app = root.appendingPathComponent("Fixture-\(index).app")
            let contents = app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            var info: [String: Any] = flags
            info["CFBundleIdentifier"] = "example.fixture.\(index)"
            info["CFBundlePackageType"] = "APPL"
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            XCTAssertEqual(MCPAccessibility.isRegularBundle(at: app), !flags.values.contains(true))
        }
    }

    func testAppsResultEscapesTSVFields() throws {
        let apps = [MCPAppInfo(name: "Text\tEdit", bundleID: "com.apple.TextEdit", pid: 42, frontmost: true)]
        let result = MCPProtocol.toolResult(.apps(apps))
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertEqual(content.first?["text"] as? String, "name\tbundle_id\tpid\tfrontmost\nText Edit\tcom.apple.TextEdit\t42\ttrue")
    }

    private func tokens(_ size: (width: Int, height: Int)) -> Int {
        Int((Double(size.width) / 28).rounded(.up)) * Int((Double(size.height) / 28).rounded(.up))
    }

    func testFittedSizeRespectsTokenBudgetAndLongEdge() {
        for detail in MCPDetail.allCases {
            for (width, height) in [(3024, 1964), (5120, 2880), (1000, 3136), (1568, 10)] {
                let size = MCPImageOutput.fitted(width: width, height: height, detail: detail)
                XCTAssertLessThanOrEqual(tokens(size), detail.tokenBudget, "\(width)×\(height) \(detail)")
                XCTAssertLessThanOrEqual(max(size.width, size.height), AppConstants.mcpImageMaxEdge)
                XCTAssertEqual(Double(size.width) / Double(size.height), Double(width) / Double(height), accuracy: 0.02 * Double(width) / Double(height))
            }
        }
        let retina = MCPImageOutput.fitted(width: 3024, height: 1964, detail: .standard)
        XCTAssertGreaterThan(tokens(retina), Int(Double(MCPDetail.standard.tokenBudget) * 0.95))
        let small = MCPImageOutput.fitted(width: 800, height: 600, detail: .standard)
        XCTAssertEqual(small.width, 800)
        XCTAssertEqual(small.height, 600)
    }

    func testSourceRectMapsReferenceCoordinatesToSourcePixels() {
        for detail in MCPDetail.allCases {
            let reference = MCPImageOutput.fitted(width: 3024, height: 1964, detail: detail)
            XCTAssertEqual(
                MCPImageOutput.sourceRect(
                    x: 0, y: 0, width: reference.width, height: reference.height, detail: detail,
                    sourceWidth: 3024, sourceHeight: 1964
                ),
                CGRect(x: 0, y: 0, width: 3024, height: 1964)
            )
            XCTAssertNil(MCPImageOutput.sourceRect(
                x: 1, y: 0, width: reference.width, height: 1, detail: detail, sourceWidth: 3024, sourceHeight: 1964
            ))
        }
        let standard = MCPImageOutput.fitted(width: 3024, height: 1964, detail: .standard)
        let rect = MCPImageOutput.sourceRect(x: 100, y: 100, width: 10, height: 10, detail: .standard, sourceWidth: 3024, sourceHeight: 1964)!
        XCTAssertEqual(rect.minX, (100 * 3024 / Double(standard.width)).rounded(.down))
        XCTAssertEqual(rect.maxX, (110 * 3024 / Double(standard.width)).rounded(.up))
        XCTAssertNil(MCPImageOutput.sourceRect(x: 0, y: 0, width: 0, height: 5, detail: .standard, sourceWidth: 3024, sourceHeight: 1964))
        XCTAssertEqual(
            MCPImageOutput.sourceRect(x: 5, y: 6, width: 7, height: 8, detail: .standard, sourceWidth: 800, sourceHeight: 600),
            CGRect(x: 5, y: 6, width: 7, height: 8)
        )
    }

    func testMarkdownBlocksOrganizeDocumentStructure() {
        var layout = ScreenCaptureService.OCRLayout()
        layout.title = ("Report", CGRect(x: 10, y: 0, width: 200, height: 30))
        layout.paragraphs = [
            ("Report", CGRect(x: 10, y: 0, width: 200, height: 30)),
            ("Intro   text\n  second line ", CGRect(x: 10, y: 40, width: 300, height: 40)),
            ("   ", CGRect(x: 10, y: 90, width: 10, height: 10)),
            ("Name", CGRect(x: 20, y: 210, width: 40, height: 20)),
            ("first item", CGRect(x: 20, y: 110, width: 80, height: 20)),
        ]
        layout.lists = [(["first item", " second\nitem "], CGRect(x: 10, y: 100, width: 300, height: 60))]
        layout.tables = [([
            .init(row: 0, column: 0, text: "Name"),
            .init(row: 0, column: 1, text: "Value"),
            .init(row: 1, column: 0, text: "a|b"),
            .init(row: 1, column: 1, text: "line\nbreak"),
            .init(row: 2, column: 0, text: "merged"),
            .init(row: 2, column: 0, text: "merged"),
        ], CGRect(x: 10, y: 200, width: 300, height: 90))]

        let blocks = ScreenCaptureService.markdownBlocks(layout)
        XCTAssertEqual(blocks.map(\.text), [
            "# Report",
            "Intro text\nsecond line",
            "- first item\n- second item",
            "| Name | Value |\n| --- | --- |\n| a\\|b | line break |\n| merged |  |",
        ])
    }

    func testMarkdownTextWithPositionsAndEmptyResult() {
        let blocks = [
            ScreenCaptureService.OCRBlock(text: "# T", rect: CGRect(x: 100, y: 40, width: 200, height: 20)),
            ScreenCaptureService.OCRBlock(text: "Body", rect: CGRect(x: 100, y: 80, width: 400, height: 60)),
        ]
        let size = (width: 1000, height: 500)
        XCTAssertEqual(MCPImageOutput.text(blocks, scaleX: 0.5, scaleY: 0.5, size: size, includePositions: false), "# T\n\nBody")
        XCTAssertEqual(
            MCPImageOutput.text(blocks, scaleX: 0.5, scaleY: 0.5, size: size, includePositions: true),
            "[image 1000×500]\n\n[50,20,100,10]\n# T\n\n[50,40,200,30]\nBody"
        )
        XCTAssertEqual(MCPImageOutput.text([], scaleX: 1, scaleY: 1, size: size, includePositions: true), AppConstants.mcpNoTextMessage)
    }

    func testImageReplyScalesPngAndReturnsMarkdown() async throws {
        let png = try textImage(width: 3136, height: 400, text: "TranSnap", x: 400, baseline: 140)
        let source = try MCPImageOutput.image(png)

        let both = MCPCaptureOptions(output: .both, detail: .standard, includePositions: false)
        guard case .image(let image, let markdown) = try await MCPImageOutput.reply(source, options: both) else {
            return XCTFail("应返回截图结果")
        }
        let returned = try MCPImageOutput.image(try XCTUnwrap(image))
        let expected = MCPImageOutput.fitted(width: 3136, height: 400, detail: .standard)
        XCTAssertEqual(returned.width, expected.width)
        XCTAssertEqual(returned.height, expected.height)
        XCTAssertTrue(try XCTUnwrap(markdown).contains("TranSnap"), markdown ?? "")

        guard case .image(let imageOnly, let noText) = try await MCPImageOutput.reply(
            source, options: MCPCaptureOptions(output: .image, detail: .low, includePositions: false)
        ) else { return XCTFail("应返回截图结果") }
        XCTAssertLessThanOrEqual(tokens(try MCPImageOutput.image(try XCTUnwrap(imageOnly)).size), MCPDetail.low.tokenBudget)
        XCTAssertNil(noText)
        guard case .image(let noImage, let textOnly) = try await MCPImageOutput.reply(
            source, options: MCPCaptureOptions(output: .text, detail: .standard, includePositions: true)
        ) else { return XCTFail("应返回截图结果") }
        XCTAssertNil(noImage)
        XCTAssertTrue(try XCTUnwrap(textOnly).hasPrefix("[image \(expected.width)×\(expected.height)]"))
    }
}

private extension CGImage {
    var size: (width: Int, height: Int) { (width, height) }
}

final class MCPPathSamplerTests: XCTestCase {
    func testStraightLinePreservesFractionalEndpointsAndPixelStep() throws {
        let expected = [[
            CGPoint(x: 0.25, y: -0.25), CGPoint(x: 4.25, y: 2.75),
            CGPoint(x: 8.25, y: 5.75), CGPoint(x: 12.25, y: 8.75),
        ]]
        XCTAssertEqual(
            try MCPPathSampler.straightLine(fromX: 0.25, fromY: -0.25, toX: 12.25, toY: 8.75, stepPx: 5),
            expected
        )
        XCTAssertEqual(try MCPPathSampler.sample(path: "M.25-.25L12.25 8.75", stepPx: 5), expected)
        let point = CGPoint(x: 0.25, y: -0.25)
        XCTAssertEqual(
            try MCPPathSampler.straightLine(fromX: point.x, fromY: point.y, toX: point.x, toY: point.y, stepPx: 5),
            [[point, point]]
        )
    }

    func testImplicitMovetoPairsAndAbsoluteAndRelativeAxisCommands() throws {
        let result = try MCPPathSampler.sample(path: "m1 2 3 4,5 6 H12 14 v2,-1 h-4 V8", stepPx: 10)
        XCTAssertEqual(result, [[
            CGPoint(x: 1, y: 2), CGPoint(x: 4, y: 6), CGPoint(x: 9, y: 12),
            CGPoint(x: 12, y: 12), CGPoint(x: 14, y: 12), CGPoint(x: 14, y: 14),
            CGPoint(x: 14, y: 13), CGPoint(x: 10, y: 13), CGPoint(x: 10, y: 8),
        ]])
    }

    func testNumberSyntaxAcceptsDecimalExponentAndAdjacentSignedValues() throws {
        let result = try MCPPathSampler.sample(path: "\tM.25-.5L2.5e+0,+3E-1,4. 5.0e-1\r\n", stepPx: 10)
        XCTAssertEqual(result, [[CGPoint(x: 0.25, y: -0.5), CGPoint(x: 2.5, y: 0.3), CGPoint(x: 4, y: 0.5)]])
        let adjacentFractions = try MCPPathSampler.sample(path: "M.6.5L1.2.1", stepPx: 10)
        XCTAssertEqual(adjacentFractions, [[CGPoint(x: 0.6, y: 0.5), CGPoint(x: 1.2, y: 0.1)]])
    }

    func testQuadraticSmoothCommandsReflectControlsAndResetAfterLine() throws {
        let points = try sampleStroke("M0 0 Q10 20 20 0 T40 0 60 0 H70 T80 0", stepPx: 3)
        XCTAssertEqual(points, try sampleStroke("M0 0 q10 20 20 0 t20 0 20 0 h10 t10 0", stepPx: 3))
        XCTAssertEqual(points, try sampleStroke("M0 0 Q10 20 20 0 30 -20 40 0 50 20 60 0 H70 Q70 0 80 0", stepPx: 3))
        XCTAssertTrue(points.contains(CGPoint(x: 10, y: 10)))
        XCTAssertTrue(points.contains(CGPoint(x: 30, y: -10)))
        XCTAssertTrue(points.contains(CGPoint(x: 50, y: 10)))
    }

    func testCubicSmoothCommandsReflectControlsAndResetAfterQuadratic() throws {
        let points = try sampleStroke("M0 0 C0 20 20 20 20 0 S40 -20 40 0 60 20 60 0 Q65 10 70 0 S80 10 90 0", stepPx: 3)
        XCTAssertEqual(
            points,
            try sampleStroke("M0 0 c0 20 20 20 20 0 s20 -20 20 0 20 20 20 0 q5 10 10 0 s10 10 20 0", stepPx: 3)
        )
        XCTAssertEqual(
            points,
            try sampleStroke("M0 0 C0 20 20 20 20 0 20 -20 40 -20 40 0 40 20 60 20 60 0 Q65 10 70 0 C70 0 80 10 90 0", stepPx: 3)
        )
        XCTAssertTrue(points.contains(CGPoint(x: 10, y: 15)))
        XCTAssertTrue(points.contains(CGPoint(x: 30, y: -15)))
        XCTAssertTrue(points.contains(CGPoint(x: 50, y: 15)))
    }

    func testTwoHalfArcsSampleAnEntireCircle() throws {
        let points = try sampleStroke("M10 0 A10 10 0 0 1 -10 0 10 10 0 0 1 10 0 Z", stepPx: 2)
        XCTAssertEqual(points.first, CGPoint(x: 10, y: 0))
        XCTAssertEqual(points.last, points.first)
        XCTAssertTrue(points.contains(CGPoint(x: -10, y: 0)))
        XCTAssertEqual(try XCTUnwrap(points.map(\.y).max()), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(points.map(\.y).min()), -10, accuracy: 1e-9)
        for point in points { XCTAssertEqual(hypot(point.x, point.y), 10, accuracy: 1e-9) }
    }

    func testArcFlagsSelectEllipseDirectionAndLength() throws {
        let short = try sampleStroke("M20 0 A20 10 0 0 1 0 10", stepPx: 2)
        let long = try sampleStroke("M20 0 A20 10 0 1 0 0 10", stepPx: 2)
        XCTAssertEqual(short.first, long.first)
        XCTAssertEqual(short.last, long.last)
        XCTAssertTrue(short.allSatisfy { $0.x >= 0 && $0.y >= 0 })
        XCTAssertTrue(long.contains { $0.x < -19 })
        XCTAssertTrue(long.contains { $0.y < -9 })
        for point in short + long {
            XCTAssertEqual(pow(point.x / 20, 2) + pow(point.y / 10, 2), 1, accuracy: 1e-9)
        }
    }

    func testRotatedArcStaysOnRotatedEllipse() throws {
        let points = try sampleStroke("M12 16 A20 10 53.13010235415598 0 1 -12 -16", stepPx: 3)
        XCTAssertEqual(points.first, CGPoint(x: 12, y: 16))
        XCTAssertEqual(points.last, CGPoint(x: -12, y: -16))
        XCTAssertTrue(points.contains { hypot($0.x + 8, $0.y - 6) < 1e-6 })
        for point in points {
            let x = 0.6 * point.x + 0.8 * point.y
            let y = -0.8 * point.x + 0.6 * point.y
            XCTAssertEqual(pow(x / 20, 2) + pow(y / 10, 2), 1, accuracy: 1e-6)
        }
    }

    func testArcRadiusCorrectionCompactFlagsAndDegenerateArcs() throws {
        let expanded = try sampleStroke("M10 0 A2 1 0 0 1 -10 0 A2 1 0 0 1 10 0", stepPx: 2)
        let compact = try sampleStroke("M10 0 a-2,-1,0,01-20 0 -2 -1 0 0120 0", stepPx: 2)
        XCTAssertEqual(compact, expanded)
        XCTAssertEqual(try XCTUnwrap(compact.map(\.y).max()), 5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(compact.map(\.y).min()), -5, accuracy: 1e-9)
        XCTAssertEqual(
            try sampleStroke("M0 0 A4 4 0 0 1 0 0 A0 4 0 0 1 4 0", stepPx: 2),
            [CGPoint(x: 0, y: 0), CGPoint(x: 2, y: 0), CGPoint(x: 4, y: 0)]
        )
    }

    func testCloseAndMoveSeparateStrokesAndResetRelativeOrigin() throws {
        let result = try MCPPathSampler.sample(path: "M10 10 L15 10 Z l0 5 m10 -5 H30", stepPx: 10)
        XCTAssertEqual(result, [
            [CGPoint(x: 10, y: 10), CGPoint(x: 15, y: 10), CGPoint(x: 10, y: 10)],
            [CGPoint(x: 10, y: 10), CGPoint(x: 10, y: 15)],
            [CGPoint(x: 20, y: 10), CGPoint(x: 30, y: 10)],
        ])
    }

    func testEverySubpathMustContainAtLeastTwoPoints() {
        for (path, stroke) in [("M0 0", 1), ("M0 0Z", 1), ("M0 0 A10 10 0 0 1 0 0", 1),
                               ("M1 1 M2 2 L3 3", 1), ("M0 0 L1 1 M2 2", 2)] {
            XCTAssertThrowsError(try MCPPathSampler.sample(path: path, stepPx: 2), path) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpDragMissingSegmentMessage(stroke: stroke)), path)
            }
        }
    }

    func testStrokeAndPointLimitsApplyToWholePath() throws {
        let maximumStrokes = String(repeating: "M0 0L1 0", count: 64)
        XCTAssertEqual(try MCPPathSampler.sample(path: maximumStrokes, stepPx: 2).count, 64)
        XCTAssertEqual(try sampleStroke("M0 0H3998", stepPx: 2).count, 2000)
        XCTAssertThrowsError(try MCPPathSampler.sample(path: maximumStrokes + "M0 0L1 0", stepPx: 2)) {
            XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpDragStrokeLimitMessage))
        }
        for path in ["M0 0H3998.1", "M0 0H3996 M0 0L0 0", "M0 0Q0 10000 0 0"] {
            XCTAssertThrowsError(try MCPPathSampler.sample(path: path, stepPx: 2), path) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpDragPointLimitMessage))
            }
        }
    }

    func testInvalidSyntaxAndNonFiniteCoordinatesFail() {
        let cases = [
            ("", AppConstants.mcpDragStartMessage(at: 0)),
            (" \t\n", AppConstants.mcpDragStartMessage(at: 3)),
            (" L0 0", AppConstants.mcpDragStartMessage(at: 1)),
            ("M,0 0L1 1", AppConstants.mcpDragNumberMessage(at: 1)),
            ("M0,,0L1 1", AppConstants.mcpDragNumberMessage(at: 3)),
            ("M0 0,L1 1", AppConstants.mcpDragNumberMessage(at: 5)),
            ("M0 0 L1 1,", AppConstants.mcpDragNumberMessage(at: 10)),
            ("M0 0 L1", AppConstants.mcpDragNumberMessage(at: 7)),
            ("M0 0 P2 3", AppConstants.mcpDragCommandMessage("P", at: 5)),
            ("M0 0 L1e+ 2", AppConstants.mcpDragNumberMessage(at: 6)),
            ("M0 0L. 1", AppConstants.mcpDragNumberMessage(at: 5)),
            ("M0 0L1 1Z 2 3", AppConstants.mcpDragCommandMessage("2", at: 10)),
            ("M0 0L1 1💡", AppConstants.mcpDragCommandMessage("💡", at: 8)),
            ("M0 0A5 5 0 2 1 10 0", AppConstants.mcpDragFlagMessage(at: 11)),
            ("M0 0A5 5 0 0 +1 10 0", AppConstants.mcpDragFlagMessage(at: 13)),
            ("M0 0A5 5 0.010 0", AppConstants.mcpDragFlagMessage(at: 16)),
            ("M0 0A5 5 0-1 0 2 3", AppConstants.mcpDragFlagMessage(at: 10)),
            ("M0 0 L1e999 0", AppConstants.mcpDragNumberMessage(at: 6)),
            ("M1e308 0 l1e308 0", AppConstants.mcpDragNonFiniteMessage),
            ("M0 0 A1e-320 1 0 0 1 1 0", AppConstants.mcpDragArcMessage),
        ]
        for (path, message) in cases {
            XCTAssertThrowsError(try MCPPathSampler.sample(path: path, stepPx: 2), path) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(message), path)
            }
        }
        XCTAssertThrowsError(try MCPPathSampler.straightLine(fromX: .nan, fromY: 0, toX: 1, toY: 1, stepPx: 2)) {
            XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpDragNonFiniteMessage))
        }
    }

    func testStepAcceptsBothBoundariesAndRejectsAdjacentOutOfRangeValues() throws {
        XCTAssertEqual(try sampleStroke("M0 0H50", stepPx: 2).count, 26)
        XCTAssertEqual(try sampleStroke("M0 0H50", stepPx: 50).count, 2)
        for stepPx in [1, 51] {
            XCTAssertThrowsError(try MCPPathSampler.sample(path: "M0 0H50", stepPx: stepPx)) {
                XCTAssertEqual($0 as? MCPRequestError, .invalidArgument(AppConstants.mcpDragInvalidStepMessage))
            }
        }
    }

    private func sampleStroke(
        _ path: String, stepPx: Int, file: StaticString = #filePath, line: UInt = #line
    ) throws -> [CGPoint] {
        let result = try MCPPathSampler.sample(path: path, stepPx: stepPx)
        XCTAssertEqual(result.count, 1, file: file, line: line)
        let points = try XCTUnwrap(result.first, file: file, line: line)
        for (a, b) in zip(points, points.dropFirst()) {
            XCTAssertLessThanOrEqual(hypot(a.x - b.x, a.y - b.y), Double(stepPx) + 1e-9, file: file, line: line)
        }
        return points
    }
}

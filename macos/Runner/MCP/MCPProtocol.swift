import Darwin
import Foundation

struct MCPCaptureOptions: Codable, Equatable {
    let output: MCPOutput
    let detail: MCPDetail
    let includePositions: Bool
}

struct MCPDragPoint: Codable, Equatable {
    let x: Double
    let y: Double
}

enum MCPToolRequest: Codable, Equatable {
    case listApps
    case listDisplays
    case listWindows
    case openApp(app: String, background: Bool, screenshot: Bool)
    case quitApp(app: String, screenshot: Bool)
    case captureScreen(displayIndex: Int, options: MCPCaptureOptions)
    case captureRect(
        displayIndex: Int, x: Int, y: Int, width: Int, height: Int,
        referenceDetail: MCPDetail, options: MCPCaptureOptions
    )
    case captureWindow(windowID: UInt32, options: MCPCaptureOptions)
    case snapshot(target: MCPAppTarget, interactiveOnly: Bool, maxDepth: Int)
    case find(target: MCPAppTarget, role: String?, text: String?)
    case click(target: MCPPointTarget, button: MCPMouseButton, count: Int, screenshot: Bool)
    case typeText(text: String, target: MCPPointTarget?, screenshot: Bool)
    case pressKey(keys: String, app: String?, target: MCPPointTarget? = nil, screenshot: Bool)
    case scroll(target: MCPPointTarget, direction: MCPScrollDirection, amount: Int, screenshot: Bool)
    case drag(image: MCPImageTarget, reference: MCPDetail, strokes: [[MCPDragPoint]], stepDelayMs: Int, screenshot: Bool)

    var requiresControl: Bool {
        switch self {
        case .openApp, .quitApp, .click, .typeText, .pressKey, .scroll, .drag: true
        case .listApps, .listDisplays, .listWindows, .captureScreen, .captureRect, .captureWindow, .snapshot, .find: false
        }
    }
}

enum MCPPointTarget: Codable, Equatable {
    case ref(String)
    case point(image: MCPImageTarget, x: Int, y: Int, reference: MCPDetail)

    var image: MCPImageTarget? {
        guard case .point(let image, _, _, _) = self else { return nil }
        return image
    }
}

enum MCPImageTarget: Codable, Equatable {
    case display(Int)
    case window(UInt32)
}

enum MCPAppTarget: Codable, Equatable {
    case frontmost
    case app(String)
    case window(UInt32)
    case ref(String)
}

struct MCPElementInfo: Codable, Equatable {
    let ref: String
    let depth: Int
    let role: String
    let name: String
    let value: String
    let enabled: Bool
    let displayIndex: Int?
    let x: Int
    let y: Int
    let width: Int
    let height: Int
}

struct MCPDisplayInfo: Codable, Equatable {
    let displayIndex: Int
    let standardWidth: Int
    let standardHeight: Int
    let lowWidth: Int
    let lowHeight: Int
}

struct MCPAppInfo: Codable, Equatable {
    let name: String
    let bundleID: String
    let pid: Int32
    let frontmost: Bool
}

struct MCPWindowInfo: Codable, Equatable {
    let windowID: UInt32
    let displayIndex: Int
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let app: String
    let title: String
}

enum MCPToolReply: Codable, Equatable {
    case apps([MCPAppInfo])
    case displays([MCPDisplayInfo])
    case windows([MCPWindowInfo])
    case image(png: Data?, markdown: String?)
    case elements(snapshot: String, complete: Bool, items: [MCPElementInfo])
    case done(message: String, png: Data?)
    case failed(message: String)
}

enum MCPRequestError: Error, Equatable {
    case unknownTool(String)
    case invalidArgument(String)
}

indirect enum MCPOrderedJSON: Equatable {
    case string(String)
    case integer(Int)
    case boolean(Bool)
    case array([MCPOrderedJSON])
    case object([(String, MCPOrderedJSON)])

    var data: Data {
        switch self {
        case .string(let value):
            return MCPProtocol.fragment(value)!
        case .integer(let value):
            return Data(String(value).utf8)
        case .boolean(let value):
            return Data((value ? "true" : "false").utf8)
        case .array(let values):
            return Data("[".utf8) + Data(values.map(\.data).joined(separator: Data(",".utf8))) + Data("]".utf8)
        case .object(let members):
            let pairs = members.map { MCPOrderedJSON.string($0.0).data + Data(":".utf8) + $0.1.data }
            return Data("{".utf8) + Data(pairs.joined(separator: Data(",".utf8))) + Data("}".utf8)
        }
    }

    static func == (lhs: MCPOrderedJSON, rhs: MCPOrderedJSON) -> Bool { lhs.data == rhs.data }
}

struct MCPParameter {
    let name: String
    let type: String
    var minimum: Int?
    var maximum: Int?
    var minLength: Int?
    var values: [String]?
    var defaultValue: MCPOrderedJSON?
    var description: String?

    var schema: MCPOrderedJSON {
        var members: [(String, MCPOrderedJSON)] = [("type", .string(type))]
        if let minimum { members.append(("minimum", .integer(minimum))) }
        if let maximum { members.append(("maximum", .integer(maximum))) }
        if let minLength { members.append(("minLength", .integer(minLength))) }
        if let values { members.append(("enum", .array(values.map(MCPOrderedJSON.string)))) }
        if let defaultValue { members.append(("default", defaultValue)) }
        if let description { members.append(("description", .string(description))) }
        return .object(members)
    }
}

struct MCPToolDefinition {
    let name: String
    let description: String
    let parameters: [MCPParameter]
    let required: [String]

    var json: MCPOrderedJSON {
        let schema: [(String, MCPOrderedJSON)] = [
            ("type", .string("object")),
            ("properties", .object(parameters.map { ($0.name, $0.schema) })),
            ("required", .array(required.map(MCPOrderedJSON.string))),
            ("additionalProperties", .boolean(false)),
        ]
        return .object([(AppConstants.mcpName, .string(name)), ("description", .string(description)), ("inputSchema", .object(schema))])
    }
}

enum MCPProtocol {
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    static let parseError = -32700
    static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams = -32602
    static let internalError = -32603

    static func initializeResult(params: [String: Any], version: String) -> [String: Any] {
        let requested = params["protocolVersion"] as? String
        let negotiated = requested.flatMap { supportedVersions.contains($0) ? $0 : nil } ?? supportedVersions[0]
        return [
            "protocolVersion": negotiated,
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": [AppConstants.mcpName: AppConstants.mcpServerName, "version": version],
        ]
    }

    static func toolDefinitions() -> [MCPToolDefinition] {
        let displayIndex = MCPParameter(name: AppConstants.mcpDisplayIndex, type: "integer", minimum: 0)
        let capture = [
            MCPParameter(name: AppConstants.mcpOutput, type: "string", values: MCPOutput.allCases.map(\.rawValue), defaultValue: .string(MCPOutput.image.rawValue)),
            MCPParameter(name: AppConstants.mcpDetail, type: "string", values: MCPDetail.allCases.map(\.rawValue), defaultValue: .string(MCPDetail.standard.rawValue)),
            MCPParameter(name: AppConstants.mcpIncludePositions, type: "boolean", defaultValue: .boolean(false)),
        ]
        let referenceDetail = MCPParameter(
            name: AppConstants.mcpReferenceDetail, type: "string", values: MCPDetail.allCases.map(\.rawValue), defaultValue: .string(MCPDetail.standard.rawValue)
        )
        let x = MCPParameter(name: AppConstants.mcpImageX, type: "integer", minimum: 0)
        let y = MCPParameter(name: AppConstants.mcpImageY, type: "integer", minimum: 0)
        let window = MCPParameter(name: AppConstants.mcpWindowID, type: "integer", minimum: 1)
        let pointTarget = [MCPParameter(name: AppConstants.mcpRef, type: "string"), window, displayIndex, x, y, referenceDetail]
        let returnScreenshot = MCPParameter(name: AppConstants.mcpReturnScreenshot, type: "boolean", defaultValue: .boolean(false))
        let app = MCPParameter(name: AppConstants.mcpAppName, type: "string")
        return MCPTool.allCases.map { tool in
            switch tool {
            case .app:
                return MCPToolDefinition(
                    name: tool.rawValue,
                    description: "Open (background:false activates), quit gracefully or list. Window x/y use standard display pixels at the visible origin. Width/height use standard window capture pixels.",
                    parameters: [
                        MCPParameter(name: AppConstants.mcpAction, type: "string", values: MCPAppAction.allCases.map(\.rawValue)),
                        app,
                        MCPParameter(name: AppConstants.mcpBackground, type: "boolean", defaultValue: .boolean(true)),
                        returnScreenshot,
                    ],
                    required: [AppConstants.mcpAction]
                )
            case .capture:
                return MCPToolDefinition(
                    name: tool.rawValue,
                    description: "Capture a display, window_id or native-res crop (display_index+x+y+width+height). Image token limits: low \(MCPDetail.low.tokenBudget), standard \(MCPDetail.standard.tokenBudget).",
                    parameters: [
                        displayIndex, window,
                        x, y,
                        MCPParameter(name: AppConstants.mcpImageWidth, type: "integer", minimum: 1),
                        MCPParameter(name: AppConstants.mcpImageHeight, type: "integer", minimum: 1),
                        referenceDetail,
                    ] + capture,
                    required: []
                )
            case .snapshot:
                return MCPToolDefinition(
                    name: tool.rawValue,
                    description: "Get accessibility refs and standard-pixel bounds, or filter by role/text. Targets app, window_id, root ref or frontmost.",
                    parameters: [
                        app, window,
                        MCPParameter(name: AppConstants.mcpRoot, type: "string"),
                        MCPParameter(name: AppConstants.mcpRole, type: "string"),
                        MCPParameter(name: AppConstants.mcpText, type: "string"),
                        MCPParameter(name: AppConstants.mcpInteractiveOnly, type: "boolean", defaultValue: .boolean(true)),
                        MCPParameter(
                            name: AppConstants.mcpMaxDepth, type: "integer", minimum: 1,
                            defaultValue: .integer(AppConstants.mcpSnapshotDefaultDepth),
                            description: "Clamped to \(AppConstants.mcpSnapshotMaxDepth)"
                        ),
                    ],
                    required: []
                )
            case .act:
                return MCPToolDefinition(
                    name: tool.rawValue,
                    description: "Prefer ref. For covered windows or image targets use window_id+x+y in window capture pixels. Use display_index+x+y for visible points. Keys target app focus.",
                    parameters: [MCPParameter(name: AppConstants.mcpAction, type: "string", values: MCPActAction.allCases.map(\.rawValue))] + pointTarget + [
                        MCPParameter(name: AppConstants.mcpButton, type: "string", values: MCPMouseButton.allCases.map(\.rawValue), defaultValue: .string(MCPMouseButton.left.rawValue)),
                        MCPParameter(name: AppConstants.mcpCount, type: "integer", minimum: 1, maximum: AppConstants.mcpMaxClickCount, defaultValue: .integer(1)),
                        MCPParameter(name: AppConstants.mcpText, type: "string", minLength: 1),
                        MCPParameter(name: AppConstants.mcpKeys, type: "string"),
                        app,
                        MCPParameter(name: AppConstants.mcpDirection, type: "string", values: MCPScrollDirection.allCases.map(\.rawValue)),
                        MCPParameter(name: AppConstants.mcpAmount, type: "integer", minimum: 1, maximum: AppConstants.mcpMaxScrollAmount, defaultValue: .integer(3)),
                        returnScreenshot,
                    ],
                    required: [AppConstants.mcpAction]
                )
            case .drag:
                let coordinates = AppConstants.mcpDragCoordinates.map { MCPParameter(name: $0, type: "integer", minimum: 0) }
                return MCPToolDefinition(
                    name: tool.rawValue,
                    description: "Drag in window_id capture pixels (including covered windows), or display_index pixels for visible points. Pass x,y,to_x,to_y or SVG path (MLHVQTCSAZ). Limits: \(AppConstants.mcpDragMaxStrokes) strokes, \(AppConstants.mcpDragMaxPoints) points.",
                    parameters: [window, displayIndex] + coordinates + [
                        MCPParameter(name: AppConstants.mcpDragPath, type: "string", minLength: 1),
                        referenceDetail,
                        MCPParameter(
                            name: AppConstants.mcpDragStep, type: "integer", minimum: AppConstants.mcpDragStepRange.lowerBound,
                            maximum: AppConstants.mcpDragStepRange.upperBound, defaultValue: .integer(AppConstants.mcpDragDefaultStep)
                        ),
                        MCPParameter(
                            name: AppConstants.mcpDragDelay, type: "integer", minimum: AppConstants.mcpDragDelayRange.lowerBound,
                            maximum: AppConstants.mcpDragDelayRange.upperBound, defaultValue: .integer(AppConstants.mcpDragDefaultDelay)
                        ),
                        returnScreenshot,
                    ],
                    required: []
                )
            }
        }
    }

    static func toolsListResult() -> Data {
        MCPOrderedJSON.object([("tools", .array(toolDefinitions().map(\.json)))]).data
    }

    static func toolRequest(params: [String: Any]) throws(MCPRequestError) -> MCPToolRequest {
        let name = params[AppConstants.mcpName] as? String ?? ""
        guard let tool = MCPTool(rawValue: name) else { throw .unknownTool(name) }
        let rawArguments = params[AppConstants.mcpArguments] ?? [String: Any]()
        guard let arguments = rawArguments as? [String: Any] else {
            throw .invalidArgument(AppConstants.mcpArgumentsObjectMessage)
        }
        let declared = Set(toolDefinitions().first { $0.name == name }!.parameters.map(\.name))
        if let unknown = arguments.keys.sorted().first(where: { !declared.contains($0) }) {
            throw .invalidArgument(AppConstants.mcpUnknownArgumentMessage(unknown))
        }

        switch tool {
        case .app:
            return try appRequest(arguments)
        case .capture:
            return try captureRequest(arguments)
        case .snapshot:
            let role = try string(arguments, AppConstants.mcpRole)
            let text = try string(arguments, AppConstants.mcpText)
            let target = try appTarget(arguments)
            if role != nil || text != nil {
                guard arguments[AppConstants.mcpInteractiveOnly] == nil, arguments[AppConstants.mcpMaxDepth] == nil else {
                    throw .invalidArgument(AppConstants.mcpSnapshotFilterConflictMessage)
                }
                return .find(target: target, role: role, text: text)
            }
            return .snapshot(
                target: target,
                interactiveOnly: try boolean(arguments, AppConstants.mcpInteractiveOnly) ?? true,
                maxDepth: min(
                    AppConstants.mcpSnapshotMaxDepth,
                    try integer(arguments, AppConstants.mcpMaxDepth, minimum: 1) ?? AppConstants.mcpSnapshotDefaultDepth
                )
            )
        case .act:
            return try actRequest(arguments)
        case .drag:
            let image = try imageTarget(arguments)
            let step = try integer(
                arguments, AppConstants.mcpDragStep, minimum: AppConstants.mcpDragStepRange.lowerBound,
                maximum: AppConstants.mcpDragStepRange.upperBound
            ) ?? AppConstants.mcpDragDefaultStep
            let delay = try integer(
                arguments, AppConstants.mcpDragDelay, minimum: AppConstants.mcpDragDelayRange.lowerBound,
                maximum: AppConstants.mcpDragDelayRange.upperBound
            ) ?? AppConstants.mcpDragDefaultDelay
            let points: [[CGPoint]]
            if let raw = arguments[AppConstants.mcpDragPath] {
                guard let path = raw as? String else {
                    throw .invalidArgument(AppConstants.mcpDragPathTypeMessage)
                }
                guard AppConstants.mcpDragCoordinates.allSatisfy({ arguments[$0] == nil }) else {
                    throw .invalidArgument(AppConstants.mcpDragTargetMessage)
                }
                points = try MCPPathSampler.sample(path: path, stepPx: step)
            } else {
                guard AppConstants.mcpDragCoordinates.allSatisfy({ arguments[$0] != nil }) else {
                    throw .invalidArgument(AppConstants.mcpDragTargetMessage)
                }
                points = try MCPPathSampler.straightLine(
                    fromX: Double(required(arguments, AppConstants.mcpImageX, minimum: 0)), fromY: Double(required(arguments, AppConstants.mcpImageY, minimum: 0)),
                    toX: Double(required(arguments, AppConstants.mcpDragToX, minimum: 0)), toY: Double(required(arguments, AppConstants.mcpDragToY, minimum: 0)), stepPx: step
                )
            }
            return .drag(
                image: image, reference: try choice(arguments, AppConstants.mcpReferenceDetail, default: MCPDetail.standard),
                strokes: points.map { $0.map { MCPDragPoint(x: $0.x, y: $0.y) } },
                stepDelayMs: delay, screenshot: try boolean(arguments, AppConstants.mcpReturnScreenshot) ?? false
            )
        }
    }

    private static func appRequest(_ arguments: [String: Any]) throws(MCPRequestError) -> MCPToolRequest {
        let action: MCPAppAction = try choice(arguments, AppConstants.mcpAction)
        let allowed: [String] = switch action {
        case .open: [AppConstants.mcpAppName, AppConstants.mcpBackground, AppConstants.mcpReturnScreenshot]
        case .quit: [AppConstants.mcpAppName, AppConstants.mcpReturnScreenshot]
        case .list, .windows, .displays: []
        }
        try validateArguments(arguments, action: action.rawValue, allowed: allowed)
        switch action {
        case .list:
            return .listApps
        case .windows:
            return .listWindows
        case .displays:
            return .listDisplays
        case .open, .quit:
            guard let app = try string(arguments, AppConstants.mcpAppName) else {
                throw .invalidArgument(AppConstants.mcpMissingArgumentMessage(AppConstants.mcpAppName))
            }
            let screenshot = try boolean(arguments, AppConstants.mcpReturnScreenshot) ?? false
            if action == .quit { return .quitApp(app: app, screenshot: screenshot) }
            return .openApp(app: app, background: try boolean(arguments, AppConstants.mcpBackground) ?? true, screenshot: screenshot)
        }
    }

    private static func captureRequest(_ arguments: [String: Any]) throws(MCPRequestError) -> MCPToolRequest {
        let rectangle = [AppConstants.mcpImageX, AppConstants.mcpImageY, AppConstants.mcpImageWidth, AppConstants.mcpImageHeight]
        let hasCrop = rectangle.contains { arguments[$0] != nil }
        if arguments[AppConstants.mcpWindowID] != nil {
            guard !hasCrop, arguments[AppConstants.mcpDisplayIndex] == nil, arguments[AppConstants.mcpReferenceDetail] == nil else {
                throw .invalidArgument(AppConstants.mcpCaptureTargetConflictMessage)
            }
            let window = try required(arguments, AppConstants.mcpWindowID, minimum: 1)
            guard let id = UInt32(exactly: window) else {
                throw .invalidArgument(AppConstants.mcpWindowNotFoundMessage(windowID: window))
            }
            return .captureWindow(windowID: id, options: try options(arguments))
        }
        if hasCrop {
            guard ([AppConstants.mcpDisplayIndex] + rectangle).allSatisfy({ arguments[$0] != nil }) else {
                throw .invalidArgument(AppConstants.mcpCaptureRectRequiredMessage)
            }
            return .captureRect(
                displayIndex: try required(arguments, AppConstants.mcpDisplayIndex, minimum: 0),
                x: try required(arguments, AppConstants.mcpImageX, minimum: 0),
                y: try required(arguments, AppConstants.mcpImageY, minimum: 0),
                width: try required(arguments, AppConstants.mcpImageWidth, minimum: 1),
                height: try required(arguments, AppConstants.mcpImageHeight, minimum: 1),
                referenceDetail: try choice(arguments, AppConstants.mcpReferenceDetail, default: MCPDetail.standard),
                options: try options(arguments)
            )
        }
        guard arguments[AppConstants.mcpReferenceDetail] == nil else {
            throw .invalidArgument(AppConstants.mcpCaptureReferenceDetailMessage)
        }
        return .captureScreen(
            displayIndex: try integer(arguments, AppConstants.mcpDisplayIndex, minimum: 0) ?? 0,
            options: try options(arguments)
        )
    }

    private static func actRequest(_ arguments: [String: Any]) throws(MCPRequestError) -> MCPToolRequest {
        let action: MCPActAction = try choice(arguments, AppConstants.mcpAction)
        let point = [AppConstants.mcpRef, AppConstants.mcpWindowID, AppConstants.mcpDisplayIndex, AppConstants.mcpImageX, AppConstants.mcpImageY, AppConstants.mcpReferenceDetail]
        let allowed: [String] = switch action {
        case .click: point + [AppConstants.mcpButton, AppConstants.mcpCount]
        case .typeText: point + [AppConstants.mcpText]
        case .pressKey: point + [AppConstants.mcpKeys, AppConstants.mcpAppName]
        case .scroll: point + [AppConstants.mcpDirection, AppConstants.mcpAmount]
        }
        try validateArguments(arguments, action: action.rawValue, allowed: allowed + [AppConstants.mcpReturnScreenshot])
        let screenshot = try boolean(arguments, AppConstants.mcpReturnScreenshot) ?? false
        switch action {
        case .click:
            let count = try integer(arguments, AppConstants.mcpCount, minimum: 1) ?? 1
            guard count <= AppConstants.mcpMaxClickCount else { throw .invalidArgument(AppConstants.mcpClickCountMessage) }
            guard let target = try pointTarget(arguments) else { throw .invalidArgument(AppConstants.mcpPointTargetMessage) }
            return .click(
                target: target, button: try choice(arguments, AppConstants.mcpButton, default: MCPMouseButton.left),
                count: count, screenshot: screenshot
            )
        case .typeText:
            guard let raw = arguments[AppConstants.mcpText] else { throw .invalidArgument(AppConstants.mcpMissingArgumentMessage(AppConstants.mcpText)) }
            guard let text = raw as? String, !text.isEmpty else {
                throw .invalidArgument(AppConstants.mcpNonEmptyStringMessage(AppConstants.mcpText))
            }
            return .typeText(text: text, target: try pointTarget(arguments), screenshot: screenshot)
        case .pressKey:
            guard let keys = try string(arguments, AppConstants.mcpKeys) else { throw .invalidArgument(AppConstants.mcpMissingArgumentMessage(AppConstants.mcpKeys)) }
            let app = try string(arguments, AppConstants.mcpAppName)
            let target = try pointTarget(arguments)
            guard app == nil || target == nil else { throw .invalidArgument(AppConstants.mcpKeyTargetMessage) }
            return .pressKey(keys: keys, app: app, target: target, screenshot: screenshot)
        case .scroll:
            let direction: MCPScrollDirection = try choice(arguments, AppConstants.mcpDirection)
            guard let target = try pointTarget(arguments) else { throw .invalidArgument(AppConstants.mcpPointTargetMessage) }
            return .scroll(
                target: target, direction: direction,
                amount: try integer(arguments, AppConstants.mcpAmount, minimum: 1, maximum: AppConstants.mcpMaxScrollAmount) ?? 3,
                screenshot: screenshot
            )
        }
    }

    private static func validateArguments(_ arguments: [String: Any], action: String, allowed: [String]) throws(MCPRequestError) {
        if let unexpected = arguments.keys.sorted().first(where: { $0 != AppConstants.mcpAction && !allowed.contains($0) }) {
            throw .invalidArgument(AppConstants.mcpUnexpectedActionArgumentMessage(argument: unexpected, action: action))
        }
    }

    private static func appTarget(_ arguments: [String: Any]) throws(MCPRequestError) -> MCPAppTarget {
        let app = try string(arguments, AppConstants.mcpAppName)
        let window = try integer(arguments, AppConstants.mcpWindowID, minimum: 1)
        let root = try string(arguments, AppConstants.mcpRoot)
        let given = [app != nil, window != nil, root != nil].filter { $0 }.count
        guard given <= 1 else { throw .invalidArgument(AppConstants.mcpTargetConflictMessage) }
        if let app { return .app(app) }
        if let window {
            guard let id = UInt32(exactly: window) else {
                throw .invalidArgument(AppConstants.mcpWindowNotFoundMessage(windowID: window))
            }
            return .window(id)
        }
        if let root { return .ref(root) }
        return .frontmost
    }

    private static func pointTarget(_ arguments: [String: Any]) throws(MCPRequestError) -> MCPPointTarget? {
        let ref = try string(arguments, AppConstants.mcpRef)
        let coordinates = [AppConstants.mcpWindowID, AppConstants.mcpDisplayIndex, AppConstants.mcpImageX,
                           AppConstants.mcpImageY, AppConstants.mcpReferenceDetail]
        guard coordinates.contains(where: { arguments[$0] != nil }) else { return ref.map(MCPPointTarget.ref) }
        guard ref == nil, let x = try integer(arguments, AppConstants.mcpImageX, minimum: 0),
              let y = try integer(arguments, AppConstants.mcpImageY, minimum: 0) else {
            throw .invalidArgument(AppConstants.mcpPointTargetMessage)
        }
        return .point(image: try imageTarget(arguments), x: x, y: y,
                      reference: try choice(arguments, AppConstants.mcpReferenceDetail, default: MCPDetail.standard))
    }

    private static func imageTarget(_ arguments: [String: Any]) throws(MCPRequestError) -> MCPImageTarget {
        let index = try integer(arguments, AppConstants.mcpDisplayIndex, minimum: 0)
        let window = try integer(arguments, AppConstants.mcpWindowID, minimum: 1, maximum: Int(UInt32.max))
        switch (index, window) {
        case (let index?, nil): return .display(index)
        case (nil, let window?): return .window(UInt32(window))
        default: throw .invalidArgument(AppConstants.mcpImageTargetMessage)
        }
    }

    private static func string(_ arguments: [String: Any], _ key: String) throws(MCPRequestError) -> String? {
        guard let raw = arguments[key] else { return nil }
        guard let value = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            throw .invalidArgument(AppConstants.mcpNonEmptyStringMessage(key))
        }
        return value
    }

    static func toolResult(_ reply: MCPToolReply) -> [String: Any] {
        switch reply {
        case .failed(let message):
            return toolError(message)
        case .apps(let apps):
            let rows = apps.map { "\(cell($0.name))\t\(cell($0.bundleID))\t\($0.pid)\t\($0.frontmost)" }
            let table = ["name\tbundle_id\tpid\tfrontmost"] + rows
            return ["content": [textContent(table.joined(separator: "\n"))], "isError": false]
        case .displays(let displays):
            let rows = displays.map {
                "\($0.displayIndex)\t\($0.standardWidth)\t\($0.standardHeight)\t\($0.lowWidth)\t\($0.lowHeight)"
            }
            let table = (["display_index\tstandard_image_width\tstandard_image_height\tlow_image_width\tlow_image_height"] + rows)
            return ["content": [textContent(table.joined(separator: "\n"))], "isError": false]
        case .windows(let windows):
            let rows = windows.map {
                "\($0.windowID)\t\($0.displayIndex)\t\($0.x)\t\($0.y)\t\($0.width)\t\($0.height)\t\(cell($0.app))\t\(cell($0.title))"
            }
            let table = ["window_id\tdisplay_index\tx\ty\twidth\theight\tapp\ttitle"] + rows
            return ["content": [textContent(table.joined(separator: "\n"))], "isError": false]
        case .image(let png, let markdown):
            var content: [[String: Any]] = []
            if let png { content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"]) }
            if let markdown { content.append(textContent(markdown)) }
            return ["content": content, "isError": false]
        case .elements(let snapshot, let complete, let items):
            let rows = items.map { item in
                let place = item.displayIndex.map { "\($0)\t\(item.x)\t\(item.y)\t\(item.width)\t\(item.height)" } ?? "\t\t\t\t"
                return "\(item.ref)\t\(item.depth)\t\(item.role)\t\(cell(item.name))\t\(cell(item.value))\t\(item.enabled)\t\(place)"
            }
            let status = complete ? "complete" : "incomplete; expand a ref with root or narrow the target"
            let table = ["snapshot \(snapshot) \(status)", "ref\tdepth\trole\tname\tvalue\tenabled\tdisplay_index\tx\ty\twidth\theight"] + rows
            return ["content": [textContent(table.joined(separator: "\n"))], "isError": false]
        case .done(let message, let png):
            var content = [textContent(message)]
            if let png { content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"]) }
            return ["content": content, "isError": false]
        }
    }

    static func toolError(_ message: String) -> [String: Any] {
        ["content": [textContent(message)], "isError": true]
    }

    static func response(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    static func fragment(_ value: Any) -> Data? {
        guard JSONSerialization.isValidJSONObject([value]) else { return nil }
        return try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
    }

    static func encode(_ object: [String: Any]) -> Data {
        if JSONSerialization.isValidJSONObject(object),
           let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) {
            return data
        }
        return internalErrorData(id: object["id"])
    }

    static func internalErrorData(id: Any?) -> Data {
        let idJSON = id.flatMap(fragment) ?? Data("null".utf8)
        return Data(#"{"jsonrpc":"2.0","id":"#.utf8) + idJSON
            + Data(#","error":{"code":\#(internalError),"message":"\#(AppConstants.mcpInternalErrorMessage)"}}"#.utf8)
    }

    static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private static func options(_ arguments: [String: Any]) throws(MCPRequestError) -> MCPCaptureOptions {
        MCPCaptureOptions(
            output: try choice(arguments, AppConstants.mcpOutput, default: MCPOutput.image),
            detail: try choice(arguments, AppConstants.mcpDetail, default: MCPDetail.standard),
            includePositions: try boolean(arguments, AppConstants.mcpIncludePositions) ?? false
        )
    }

    private static func choice<T: RawRepresentable & CaseIterable>(
        _ arguments: [String: Any], _ key: String, default defaultValue: T? = nil
    ) throws(MCPRequestError) -> T where T.RawValue == String {
        guard let raw = arguments[key] else {
            guard let defaultValue else { throw .invalidArgument(AppConstants.mcpMissingArgumentMessage(key)) }
            return defaultValue
        }
        guard let value = (raw as? String).flatMap(T.init(rawValue:)) else {
            throw .invalidArgument(AppConstants.mcpChoiceArgumentMessage(key, choices: T.allCases.map(\.rawValue)))
        }
        return value
    }

    private static func boolean(_ arguments: [String: Any], _ key: String) throws(MCPRequestError) -> Bool? {
        guard let raw = arguments[key] else { return nil }
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw .invalidArgument(AppConstants.mcpBooleanArgumentMessage(key))
        }
        return number.boolValue
    }

    private static func required(_ arguments: [String: Any], _ key: String, minimum: Int) throws(MCPRequestError) -> Int {
        guard let value = try integer(arguments, key, minimum: minimum) else {
            throw .invalidArgument(AppConstants.mcpMissingArgumentMessage(key))
        }
        return value
    }

    private static func integer(
        _ arguments: [String: Any], _ key: String, minimum: Int, maximum: Int? = nil
    ) throws(MCPRequestError) -> Int? {
        guard let raw = arguments[key] else { return nil }
        let upper = maximum ?? Int.max
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == number.doubleValue.rounded(), number.doubleValue >= Double(minimum),
              number.compare(NSNumber(value: upper)) != .orderedDescending, number.intValue >= minimum else {
            throw .invalidArgument(AppConstants.mcpIntegerArgumentMessage(key, minimum: minimum, maximum: maximum))
        }
        return number.intValue
    }

    private static func cell(_ text: String) -> String {
        text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func textContent(_ text: String) -> [String: Any] {
        ["type": "text", "text": text]
    }
}

final class MCPForwardCall {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var cancelled = false

    func run(_ request: MCPToolRequest, path: String) -> MCPToolReply? {
        let connected: Int32
        do {
            connected = try MCPSocket.connect(path: path)
        } catch MCPSocketError.notRunning {
            return .failed(message: AppConstants.mcpNotRunningMessage)
        } catch {
            return .failed(message: AppConstants.mcpConnectFailedMessage(error.localizedDescription))
        }
        guard attach(connected) else { return nil }
        defer { detachAndClose(connected) }
        do {
            try MCPSocket.writeLine(JSONEncoder().encode(request), to: connected)
            guard let line = try MCPSocket.readLine(from: connected) else {
                return isCancelled ? nil : .failed(message: AppConstants.mcpConnectionClosedMessage)
            }
            return try JSONDecoder().decode(MCPToolReply.self, from: line)
        } catch is DecodingError {
            return isCancelled ? nil : .failed(message: AppConstants.mcpVersionMismatchMessage)
        } catch {
            return isCancelled ? nil : .failed(message: AppConstants.mcpCommunicationFailedMessage(error.localizedDescription))
        }
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private func attach(_ connected: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else {
            close(connected)
            return false
        }
        fd = connected
        return true
    }

    private func detachAndClose(_ connected: Int32) {
        lock.lock()
        fd = -1
        lock.unlock()
        close(connected)
    }
}

final class MCPHelperSession {
    private let socketPath: String
    private let version: String
    private let write: (Data) -> Void
    private let lock = NSLock()
    private var calls: [String: MCPForwardCall] = [:]

    init(socketPath: String, version: String, write: @escaping (Data) -> Void) {
        self.socketPath = socketPath
        self.version = version
        self.write = write
    }

    func receive(_ line: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) else {
            return emit(MCPProtocol.error(id: NSNull(), code: MCPProtocol.parseError, message: AppConstants.mcpParseErrorMessage))
        }
        guard let object = message as? [String: Any], object["jsonrpc"] as? String == "2.0",
              let method = object["method"] as? String else {
            let id = (message as? [String: Any])?["id"] ?? NSNull()
            return emit(MCPProtocol.error(id: id, code: MCPProtocol.invalidRequest, message: "Invalid Request"))
        }
        let params = object["params"] as? [String: Any] ?? [:]
        guard let id = object["id"] else { return notify(method, params: params) }
        guard let key = Self.key(id) else {
            return emit(MCPProtocol.error(id: NSNull(), code: MCPProtocol.invalidRequest, message: "Invalid Request"))
        }

        switch method {
        case "initialize":
            emit(MCPProtocol.response(id: id, result: MCPProtocol.initializeResult(params: params, version: version)))
        case "ping":
            emit(MCPProtocol.response(id: id, result: [:]))
        case "tools/list":
            emitRaw(id: id, result: MCPProtocol.toolsListResult())
        case "tools/call":
            call(id: id, key: key, params: params)
        default:
            emit(MCPProtocol.error(id: id, code: MCPProtocol.methodNotFound, message: AppConstants.mcpMethodNotFoundMessage(method)))
        }
    }

    private func call(id: Any, key: String, params: [String: Any]) {
        let request: MCPToolRequest
        do {
            request = try MCPProtocol.toolRequest(params: params)
        } catch {
            switch error {
            case .unknownTool(let name):
                return emit(MCPProtocol.error(id: id, code: MCPProtocol.invalidParams, message: AppConstants.mcpUnknownToolMessage(name)))
            case .invalidArgument(let message):
                return emit(MCPProtocol.response(id: id, result: MCPProtocol.toolError(message)))
            }
        }

        let forward = MCPForwardCall()
        lock.lock()
        calls[key] = forward
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let reply = forward.run(request, path: socketPath)
            lock.lock()
            if calls[key] === forward { calls[key] = nil }
            lock.unlock()
            guard let reply else { return }
            emit(MCPProtocol.response(id: id, result: MCPProtocol.toolResult(reply)))
        }
    }

    private func notify(_ method: String, params: [String: Any]) {
        guard method == "notifications/cancelled", let id = params["requestId"], let key = Self.key(id) else { return }
        lock.lock()
        let forward = calls[key]
        lock.unlock()
        forward?.cancel()
    }

    private func emitRaw(id: Any, result: Data) {
        guard let idJSON = MCPProtocol.fragment(id) else {
            lock.lock()
            defer { lock.unlock() }
            write(MCPProtocol.internalErrorData(id: nil))
            return
        }
        var data = Data(#"{"jsonrpc":"2.0","id":"#.utf8)
        data.append(idJSON)
        data.append(Data(#","result":"#.utf8))
        data.append(result)
        data.append(Data("}".utf8))
        lock.lock()
        defer { lock.unlock() }
        write(data)
    }

    private func emit(_ object: [String: Any]) {
        let data = MCPProtocol.encode(object)
        lock.lock()
        defer { lock.unlock() }
        write(data)
    }

    private static func key(_ id: Any) -> String? {
        if let text = id as? String { return "s:\(text)" }
        if let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return "n:\(number.stringValue)" }
        return nil
    }
}

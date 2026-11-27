import Darwin
import Foundation

/// Zero-dependency Model Context Protocol (MCP) JSON-RPC 2.0 server over `stdio`.
/// Bridges MCP clients (Claude Desktop, Claude Code, Cursor, Zed, Windsurf, T3 Code) directly
/// to Pasto's sub-millisecond `pasto.sock` IPC server (with automatic direct SQLite fallback).
@MainActor
public enum PastoMCPServer {
    public nonisolated static let defaultProtocolVersion = "2024-11-05"

    /// Runs the blocking line-delimited JSON-RPC 2.0 loop over `stdin` / `stdout`.
    public static func runStdioLoop(socketURL: URL = PastoSocketPaths.defaultSocketURL()) {
        // Unbuffered stdout for immediate JSON-RPC delivery
        setbuf(Darwin.stdout, nil)

        while let line = Swift.readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let responseLine = handleJSONRPCMessage(trimmed, socketURL: socketURL) {
                if let data = (responseLine + "\n").data(using: .utf8) {
                    FileHandle.standardOutput.write(data)
                }
            }
        }
    }

    /// Processes a single JSON-RPC 2.0 request or notification line and returns a JSON-RPC response line (or `nil` for notifications).
    public static func handleJSONRPCMessage(
        _ line: String,
        socketURL: URL = PastoSocketPaths.defaultSocketURL()
    ) -> String? {
        guard let rawData = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            return encodeError(id: NSNull(), code: -32700, message: "Parse error")
        }

        let hasID = json.keys.contains("id")
        let requestID: Any = json["id"] ?? NSNull()
        guard let method = json["method"] as? String else {
            return hasID ? encodeError(id: requestID, code: -32600, message: "Invalid Request: missing method") : nil
        }

        // JSON-RPC notifications do not expect a response
        if !hasID || method.hasPrefix("notifications/") {
            return nil
        }

        let params = json["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let clientVersion = params["protocolVersion"] as? String
            let negotiatedVersion = (clientVersion == "2025-03-26" || clientVersion == "2024-11-05")
                ? clientVersion!
                : defaultProtocolVersion
            let result: [String: Any] = [
                "protocolVersion": negotiatedVersion,
                "capabilities": [
                    "tools": ["listChanged": false],
                    "resources": ["subscribe": false, "listChanged": false]
                ],
                "serverInfo": [
                    "name": "pasto-mcp",
                    "version": "0.5.1"
                ]
            ]
            return encodeResult(id: requestID, result: result)

        case "ping":
            return encodeResult(id: requestID, result: [:])

        case "tools/list":
            return encodeResult(id: requestID, result: ["tools": toolDefinitions()])

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return encodeError(id: requestID, code: -32602, message: "Missing tool name")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let callResult = executeTool(name: toolName, args: args, socketURL: socketURL)
            return encodeResult(id: requestID, result: callResult)

        case "resources/list":
            let resources = listResources(socketURL: socketURL)
            return encodeResult(id: requestID, result: ["resources": resources])

        case "resources/read":
            guard let uri = params["uri"] as? String else {
                return encodeError(id: requestID, code: -32602, message: "Missing resource uri")
            }
            switch readResource(uri: uri, socketURL: socketURL) {
            case .success(let contents):
                return encodeResult(id: requestID, result: ["contents": contents])
            case .failure(let err):
                return encodeError(id: requestID, code: -32602, message: err.localizedDescription)
            }

        default:
            return encodeError(id: requestID, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Tool Schema Definitions

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "clipboard_status",
                "description": "Report Pasto clipboard daemon status, backend mode (ipc vs direct-sqlite), and item/pinboard counts.",
                "annotations": ["readOnlyHint": true],
                "inputSchema": [
                    "type": "object",
                    "properties": [:] as [String: Any]
                ]
            ],
            [
                "name": "clipboard_list",
                "description": "List recent macOS clipboard history items with semantic kind (text, code, link, image, color, file), source app, and Pinboards.",
                "annotations": ["readOnlyHint": true],
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "limit": ["type": "integer", "description": "Max items to return (default 20)"],
                        "kind": ["type": "string", "enum": ["text", "code", "link", "image", "color", "file"]],
                        "app": ["type": "string", "description": "Filter by source app name or bundle ID"],
                        "pinboard": ["type": "string", "description": "Filter by Pinboard name or ID"],
                        "since": ["type": "string", "enum": ["today", "yesterday", "week", "month"]],
                        "pinnedOnly": ["type": "boolean"]
                    ]
                ]
            ],
            [
                "name": "clipboard_search",
                "description": "Search clipboard history across text, code, webpage titles, URLs, filenames, source apps, and Vision OCR text inside screenshots.",
                "annotations": ["readOnlyHint": true],
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Search query"],
                        "kind": ["type": "string", "enum": ["text", "code", "link", "image", "color", "file"]],
                        "app": ["type": "string"],
                        "pinboard": ["type": "string"],
                        "since": ["type": "string", "enum": ["today", "yesterday", "week", "month"]],
                        "limit": ["type": "integer"]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "clipboard_get",
                "description": "Fetch full content of a clipboard item (1 = newest, 'latest', short ID, or UUID). For screenshots/images, returns BOTH a multimodal image/png block AND extracted Vision OCR text.",
                "annotations": ["readOnlyHint": true],
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "target": ["type": "string", "description": "1-based index (default '1'), 'latest', short ID prefix, or UUID"]
                    ]
                ]
            ],
            [
                "name": "clipboard_add",
                "description": "Add text, an image file, or file paths into Pasto history and optionally onto a Pinboard or the live macOS clipboard.",
                "annotations": ["readOnlyHint": false],
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "text": ["type": "string", "description": "Text, code, URL, or color hex to store"],
                        "imagePath": ["type": "string", "description": "Path to an image file to add"],
                        "filePaths": ["type": "array", "items": ["type": "string"], "description": "File paths to add"],
                        "title": ["type": "string", "description": "Optional custom card title"],
                        "pinboard": ["type": "string", "description": "Optional Pinboard name to pin the item into"],
                        "createPinboard": ["type": "boolean", "description": "Create the Pinboard if it does not exist"],
                        "noClipboard": ["type": "boolean", "description": "If true, save to Pasto without overwriting the active macOS clipboard"]
                    ]
                ]
            ],
            [
                "name": "clipboard_copy",
                "description": "Copy an existing Pasto history item back onto the active macOS clipboard.",
                "annotations": ["readOnlyHint": false],
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "target": ["type": "string", "description": "Item index ('1'), short ID, or UUID"],
                        "plainText": ["type": "boolean", "description": "Strip rich formatting when copying"]
                    ],
                    "required": ["target"]
                ]
            ],
            [
                "name": "pinboard_manage",
                "description": "List, create, pin to, unpin from, or rename items and Pinboards.",
                "annotations": ["readOnlyHint": false],
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["list", "create", "pin", "unpin", "rename_item"]],
                        "target": ["type": "string", "description": "Target item (for pin, unpin, rename_item)"],
                        "pinboard": ["type": "string", "description": "Pinboard name or ID"],
                        "title": ["type": "string", "description": "New Pinboard name (for create) or item title (for rename_item)"],
                        "color": ["type": "string", "description": "Pinboard color (red, orange, yellow, green, mint, blue, indigo, purple, pink, gray, or #HEX)"]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "paste_stack",
                "description": "Inspect or manipulate Pasto's sequential Paste Stack queue.",
                "annotations": ["readOnlyHint": false],
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["status", "push", "pop", "clear", "reverse"]],
                        "targets": ["type": "array", "items": ["type": "string"], "description": "Items to enqueue when action='push'"]
                    ],
                    "required": ["action"]
                ]
            ]
        ]
    }

    // MARK: - Tool Execution

    private static func executeTool(name: String, args: [String: Any], socketURL: URL) -> [String: Any] {
        switch name {
        case "clipboard_status":
            let resp = PastoCLIRunner.dispatchOptionA(request: PastoIPCRequest(command: .status), socketURL: socketURL)
            return wrapIPCResponse(resp)

        case "clipboard_list":
            let req = PastoIPCRequest(
                command: .list,
                pinboard: args["pinboard"] as? String,
                kindFilter: args["kind"] as? String,
                appFilter: args["app"] as? String,
                sinceFilter: args["since"] as? String,
                pinnedOnly: args["pinnedOnly"] as? Bool,
                limit: args["limit"] as? Int ?? 20
            )
            return wrapIPCResponse(PastoCLIRunner.dispatchOptionA(request: req, socketURL: socketURL))

        case "clipboard_search":
            guard let query = args["query"] as? String, !query.isEmpty else {
                return toolError("Missing required parameter 'query'")
            }
            let req = PastoIPCRequest(
                command: .search,
                query: query,
                pinboard: args["pinboard"] as? String,
                kindFilter: args["kind"] as? String,
                appFilter: args["app"] as? String,
                sinceFilter: args["since"] as? String,
                limit: args["limit"] as? Int ?? 25
            )
            return wrapIPCResponse(PastoCLIRunner.dispatchOptionA(request: req, socketURL: socketURL))

        case "clipboard_get":
            let target = (args["target"] as? String) ?? "1"
            let req = PastoIPCRequest(command: .get, targets: [target], includeRawData: true)
            let resp = PastoCLIRunner.dispatchOptionA(request: req, socketURL: socketURL)
            guard resp.ok, let item = resp.item else {
                return toolError(resp.error ?? "Item not found")
            }

            // Multimodal Vision support: deliver image/png block + OCR metadata directly to the LLM!
            if item.contentType == "image", let rawBase64 = resp.rawImageBase64 {
                var cleanResp = resp
                cleanResp.rawImageBase64 = nil
                let metaJSON = encodeCleanJSON(cleanResp)
                return [
                    "isError": false,
                    "content": [
                        [
                            "type": "image",
                            "data": rawBase64,
                            "mimeType": "image/png"
                        ],
                        [
                            "type": "text",
                            "text": metaJSON
                        ]
                    ]
                ]
            }
            return wrapIPCResponse(resp)

        case "clipboard_add":
            let title = args["title"] as? String
            let pinboard = args["pinboard"] as? String
            let createBoard = args["createPinboard"] as? Bool ?? true
            let noClip = args["noClipboard"] as? Bool ?? false

            let req: PastoIPCRequest
            if let imagePath = args["imagePath"] as? String, !imagePath.isEmpty {
                req = PastoIPCRequest(
                    command: .addImage,
                    title: title,
                    pinboard: pinboard,
                    createPinboardIfMissing: createBoard,
                    imagePath: imagePath,
                    noClipboard: noClip
                )
            } else if let filePaths = args["filePaths"] as? [String], !filePaths.isEmpty {
                req = PastoIPCRequest(
                    command: .addFiles,
                    title: title,
                    pinboard: pinboard,
                    createPinboardIfMissing: createBoard,
                    filePaths: filePaths,
                    noClipboard: noClip
                )
            } else if let text = args["text"] as? String, !text.isEmpty {
                req = PastoIPCRequest(
                    command: .addText,
                    text: text,
                    title: title,
                    pinboard: pinboard,
                    createPinboardIfMissing: createBoard,
                    noClipboard: noClip
                )
            } else {
                return toolError("Provide 'text', 'imagePath', or 'filePaths'")
            }
            return wrapIPCResponse(PastoCLIRunner.dispatchOptionA(request: req, socketURL: socketURL))

        case "clipboard_copy":
            guard let target = args["target"] as? String else {
                return toolError("Missing 'target'")
            }
            let req = PastoIPCRequest(
                command: .copy,
                targets: [target],
                plainText: args["plainText"] as? Bool
            )
            return wrapIPCResponse(PastoCLIRunner.dispatchOptionA(request: req, socketURL: socketURL))

        case "pinboard_manage":
            guard let action = args["action"] as? String else {
                return toolError("Missing 'action'")
            }
            let req: PastoIPCRequest
            switch action {
            case "list":
                req = PastoIPCRequest(command: .pinboardsList)
            case "create":
                req = PastoIPCRequest(
                    command: .pinboardCreate,
                    title: args["title"] as? String ?? args["pinboard"] as? String,
                    color: args["color"] as? String
                )
            case "pin":
                guard let target = args["target"] as? String else { return toolError("Missing 'target'") }
                req = PastoIPCRequest(
                    command: .pin,
                    targets: [target],
                    pinboard: args["pinboard"] as? String,
                    createPinboardIfMissing: true,
                    color: args["color"] as? String
                )
            case "unpin":
                guard let target = args["target"] as? String else { return toolError("Missing 'target'") }
                req = PastoIPCRequest(
                    command: .unpin,
                    targets: [target],
                    pinboard: args["pinboard"] as? String
                )
            case "rename_item":
                guard let target = args["target"] as? String else { return toolError("Missing 'target'") }
                let newTitle = args["title"] as? String
                req = PastoIPCRequest(
                    command: .rename,
                    targets: [target],
                    title: newTitle,
                    clearTitle: (newTitle?.isEmpty ?? true)
                )
            default:
                return toolError("Unsupported pinboard_manage action '\(action)'")
            }
            return wrapIPCResponse(PastoCLIRunner.dispatchOptionA(request: req, socketURL: socketURL))

        case "paste_stack":
            guard let action = args["action"] as? String else {
                return toolError("Missing 'action'")
            }
            let req: PastoIPCRequest
            switch action {
            case "status": req = PastoIPCRequest(command: .stackStatus)
            case "push": req = PastoIPCRequest(command: .stackPush, targets: (args["targets"] as? [String]) ?? ["1"])
            case "pop": req = PastoIPCRequest(command: .stackPop)
            case "clear": req = PastoIPCRequest(command: .stackClear)
            case "reverse": req = PastoIPCRequest(command: .stackReverse)
            default: return toolError("Unsupported paste_stack action '\(action)'")
            }
            return wrapIPCResponse(PastoCLIRunner.dispatchOptionA(request: req, socketURL: socketURL))

        default:
            return toolError("Unknown tool '\(name)'")
        }
    }

    // MARK: - MCP Resources

    private struct ResourceNotFoundError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func listResources(socketURL: URL) -> [[String: Any]] {
        var resources: [[String: Any]] = [
            [
                "uri": "pasto://clipboard/latest",
                "name": "Latest Clipboard Item",
                "description": "Most recently copied or used item in Pasto",
                "mimeType": "application/json"
            ],
            [
                "uri": "pasto://clipboard/recent",
                "name": "Recent Clipboard History",
                "description": "Recent 20 clipboard items with metadata",
                "mimeType": "application/json"
            ],
            [
                "uri": "pasto://pinboards",
                "name": "All Pinboards",
                "description": "Configured Pasto Pinboards and item counts",
                "mimeType": "application/json"
            ]
        ]

        let boardsResp = PastoCLIRunner.dispatchOptionA(request: PastoIPCRequest(command: .pinboardsList), socketURL: socketURL)
        for board in boardsResp.pinboards ?? [] {
            let encodedName = board.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? board.shortID
            resources.append([
                "uri": "pasto://pinboard/\(encodedName)",
                "name": "Pinboard: \(board.name)",
                "description": "\(board.itemCount) pinned item(s) (\(board.colorHex))",
                "mimeType": "application/json"
            ])
        }
        return resources
    }

    private static func readResource(uri: String, socketURL: URL) -> Result<[[String: Any]], Error> {
        switch uri {
        case "pasto://clipboard/latest":
            let resp = PastoCLIRunner.dispatchOptionA(
                request: PastoIPCRequest(command: .get, targets: ["1"], includeRawData: false),
                socketURL: socketURL
            )
            return .success([[
                "uri": uri,
                "mimeType": "application/json",
                "text": encodeCleanJSON(resp)
            ]])

        case "pasto://clipboard/recent":
            let resp = PastoCLIRunner.dispatchOptionA(
                request: PastoIPCRequest(command: .list, limit: 20),
                socketURL: socketURL
            )
            return .success([[
                "uri": uri,
                "mimeType": "application/json",
                "text": encodeCleanJSON(resp)
            ]])

        case "pasto://pinboards":
            let resp = PastoCLIRunner.dispatchOptionA(
                request: PastoIPCRequest(command: .pinboardsList),
                socketURL: socketURL
            )
            return .success([[
                "uri": uri,
                "mimeType": "application/json",
                "text": encodeCleanJSON(resp)
            ]])

        default:
            let prefix = "pasto://pinboard/"
            if uri.hasPrefix(prefix) {
                let rawBoard = String(uri.dropFirst(prefix.count))
                let boardName = rawBoard.removingPercentEncoding ?? rawBoard
                let resp = PastoCLIRunner.dispatchOptionA(
                    request: PastoIPCRequest(command: .list, pinboard: boardName, limit: 100),
                    socketURL: socketURL
                )
                return .success([[
                    "uri": uri,
                    "mimeType": "application/json",
                    "text": encodeCleanJSON(resp)
                ]])
            }
            return .failure(ResourceNotFoundError(message: "Unknown resource URI: \(uri)"))
        }
    }

    // MARK: - Encoding Helpers

    private static func wrapIPCResponse(_ resp: PastoIPCResponse) -> [String: Any] {
        var cleaned = resp
        cleaned.rawImageBase64 = nil
        cleaned.rawDataBase64 = nil
        return [
            "isError": !resp.ok,
            "content": [
                [
                    "type": "text",
                    "text": encodeCleanJSON(cleaned)
                ]
            ]
        ]
    }

    private static func toolError(_ message: String) -> [String: Any] {
        [
            "isError": true,
            "content": [
                [
                    "type": "text",
                    "text": message
                ]
            ]
        ]
    }

    private static func encodeCleanJSON(_ resp: PastoIPCResponse) -> String {
        guard let data = try? PastoIPCCodec.makeEncoder(pretty: true).encode(resp),
              let str = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false}"
        }
        return str
    }

    private static func encodeResult(id: Any, result: [String: Any]) -> String {
        let envelope: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return "{\"jsonrpc\":\"2.0\",\"id\":null,\"result\":{}}"
        }
        return str
    }

    private static func encodeError(id: Any, code: Int, message: String) -> String {
        let envelope: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}"
        }
        return str
    }
}

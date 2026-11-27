import Darwin
import Foundation

public struct PastoCLIResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stdoutBinary: Data?
    public let stderr: String

    public nonisolated init(
        exitCode: Int32,
        stdout: String = "",
        stdoutBinary: Data? = nil,
        stderr: String = ""
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stdoutBinary = stdoutBinary
        self.stderr = stderr
    }
}

@MainActor
public enum PastoCLIRunner {
    /// Executes CLI arguments using Option A:
    /// 1. Connects to live `Pasto.app` over Unix domain socket (`pasto.sock`) when running.
    /// 2. Falls back transparently to direct `PersistenceController` Core Data access when `Pasto.app` is closed.
    public static func run(
        arguments: [String],
        stdinReader: () -> String? = defaultStdinReader,
        stdoutIsTTY: Bool = (isatty(STDOUT_FILENO) != 0)
    ) -> PastoCLIResult {
        let invocation: PastoParsedInvocation
        do {
            invocation = try PastoCLIParser.parse(arguments: arguments, stdinReader: stdinReader)
        } catch {
            return PastoCLIResult(exitCode: 2, stderr: "Error: \(error.localizedDescription)\n")
        }

        switch invocation {
        case .help:
            return PastoCLIResult(exitCode: 0, stdout: PastoCLIParser.helpText + "\n")
        case .version:
            return PastoCLIResult(exitCode: 0, stdout: PastoCLIParser.versionString + "\n")
        case .mcp(let httpMode, let host, let port, let socketOverride):
            let socketURL = socketOverride.map { URL(fileURLWithPath: $0) } ?? PastoSocketPaths.defaultSocketURL()
            if httpMode {
                let server = PastoMCPHTTPServer(host: host, port: port, socketURL: socketURL)
                do {
                    try server.start()
                } catch {
                    return PastoCLIResult(exitCode: 1, stderr: "Error starting Pasto MCP Streamable HTTP server: \(error.localizedDescription)\n")
                }
                FileHandle.standardError.write(Data("Pasto MCP Streamable HTTP server listening on \(server.endpointURLString)\n".utf8))
                dispatchMain()
            } else {
                PastoMCPServer.runStdioLoop(socketURL: socketURL)
                return PastoCLIResult(exitCode: 0)
            }
        case .execute(
            let request,
            let jsonOutput,
            let quietOutput,
            let rawOutput,
            let ocrOnly,
            let outputPath,
            let socketOverride
        ):
            let socketURL = socketOverride.map { URL(fileURLWithPath: $0) } ?? PastoSocketPaths.defaultSocketURL()
            let response = dispatchOptionA(request: request, socketURL: socketURL)

            if jsonOutput {
                // Omit bulky base64 blob from JSON metadata view
                var cleanResponse = response
                cleanResponse.rawImageBase64 = nil
                cleanResponse.rawDataBase64 = nil
                if let data = try? PastoIPCCodec.makeEncoder(pretty: true).encode(cleanResponse),
                   let str = String(data: data, encoding: .utf8) {
                    return PastoCLIResult(exitCode: response.ok ? 0 : 1, stdout: str + "\n")
                }
            }

            guard response.ok else {
                return PastoCLIResult(
                    exitCode: 1,
                    stderr: "Error: \(response.error ?? "Unknown Pasto error")\n"
                )
            }

            return formatHumanOutput(
                request: request,
                response: response,
                quiet: quietOutput,
                raw: rawOutput,
                ocrOnly: ocrOnly,
                outputPath: outputPath,
                stdoutIsTTY: stdoutIsTTY
            )
        }
    }

    public static func dispatchOptionA(request: PastoIPCRequest, socketURL: URL) -> PastoIPCResponse {
        do {
            return try PastoIPCClient.send(request, socketURL: socketURL)
        } catch {
            // Option A Fallback: Pasto.app is not running — execute directly against Core Data SQLite store
            let controller = (Darwin.getenv("PASTO_STORE_PATH") != nil)
                ? PersistenceController(inMemory: false)
                : PersistenceController.shared
            let manager = ClipboardHistoryManager(persistenceController: controller)
            let executor = PastoCommandExecutor(
                historyManager: manager,
                pasteStackManager: .shared,
                clipboardMonitor: nil,
                backendMode: "direct-sqlite",
                socketPath: socketURL.path,
                storePath: PersistenceController.storeURL().path
            )
            return executor.execute(request)
        }
    }

    public nonisolated static func defaultStdinReader() -> String? {
        guard isatty(STDIN_FILENO) == 0 else { return nil }
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard !data.isEmpty, let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    // MARK: - Human & Pipe Output Formatting

    public static func formatHumanOutput(
        request: PastoIPCRequest,
        response: PastoIPCResponse,
        quiet: Bool,
        raw: Bool,
        ocrOnly: Bool,
        outputPath: String?,
        stdoutIsTTY: Bool
    ) -> PastoCLIResult {
        switch request.command {
        case .get:
            guard let item = response.item else {
                return PastoCLIResult(exitCode: 1, stderr: "Error: Item not found\n")
            }

            if let rawBase64 = response.rawDataBase64, let utiData = Data(base64Encoded: rawBase64) {
                if let outputPath {
                    let expanded = (outputPath as NSString).expandingTildeInPath
                    do {
                        try utiData.write(to: URL(fileURLWithPath: expanded))
                        return PastoCLIResult(
                            exitCode: 0,
                            stdout: "Saved \(response.rawDataUTI ?? "format") (\(utiData.count) bytes) to \(expanded)\n"
                        )
                    } catch {
                        return PastoCLIResult(exitCode: 1, stderr: "Error writing \(expanded): \(error.localizedDescription)\n")
                    }
                }
                if let utf8 = String(data: utiData, encoding: .utf8), stdoutIsTTY {
                    return PastoCLIResult(exitCode: 0, stdout: utf8 + (utf8.hasSuffix("\n") ? "" : "\n"))
                }
                return PastoCLIResult(exitCode: 0, stdoutBinary: utiData)
            }

            if ocrOnly {
                let text = item.ocrText ?? ""
                if let outputPath {
                    do {
                        try text.write(toFile: (outputPath as NSString).expandingTildeInPath, atomically: true, encoding: .utf8)
                        return PastoCLIResult(exitCode: 0, stdout: "Saved OCR text to \(outputPath)\n")
                    } catch {
                        return PastoCLIResult(exitCode: 1, stderr: "Error writing \(outputPath): \(error.localizedDescription)\n")
                    }
                }
                let suffix = (raw || text.hasSuffix("\n") || text.isEmpty) ? "" : "\n"
                return PastoCLIResult(exitCode: 0, stdout: text + suffix)
            }

            if item.contentType == "image" {
                let imgData = response.rawImageBase64.flatMap { Data(base64Encoded: $0) }
                if let outputPath, let imgData {
                    let expanded = (outputPath as NSString).expandingTildeInPath
                    do {
                        try imgData.write(to: URL(fileURLWithPath: expanded))
                        return PastoCLIResult(exitCode: 0, stdout: "Saved image (\(imgData.count) bytes) to \(expanded)\n")
                    } catch {
                        return PastoCLIResult(exitCode: 1, stderr: "Error writing \(expanded): \(error.localizedDescription)\n")
                    }
                }
                if !stdoutIsTTY, let imgData {
                    return PastoCLIResult(exitCode: 0, stdoutBinary: imgData)
                }
                let dims = (item.imageWidth != nil && item.imageHeight != nil)
                    ? "\(item.imageWidth!)×\(item.imageHeight!)"
                    : "unknown dimensions"
                var summary = "Image [\(item.shortID)] (\(dims))\n"
                if let ocr = item.ocrText, !ocr.isEmpty {
                    summary += "OCR:\n\(ocr)\n"
                } else {
                    summary += "Tip: pass `--out file.png` or pipe stdout (`pasto get \(item.index) > image.png`) to export raw image bytes.\n"
                }
                return PastoCLIResult(exitCode: 0, stdout: summary)
            }

            let body: String
            if let paths = item.filePaths, !paths.isEmpty {
                body = paths.joined(separator: "\n")
            } else {
                body = item.textContent ?? ""
            }

            if let outputPath {
                let expanded = (outputPath as NSString).expandingTildeInPath
                do {
                    try body.write(toFile: expanded, atomically: true, encoding: .utf8)
                    return PastoCLIResult(exitCode: 0, stdout: "Saved item \(item.shortID) to \(expanded)\n")
                } catch {
                    return PastoCLIResult(exitCode: 1, stderr: "Error writing \(expanded): \(error.localizedDescription)\n")
                }
            }

            let suffix = (raw || body.hasSuffix("\n")) ? "" : "\n"
            return PastoCLIResult(exitCode: 0, stdout: body + suffix)

        case .list, .search:
            let items = response.items ?? []
            if items.isEmpty {
                return PastoCLIResult(exitCode: 0, stdout: quiet ? "" : "No matching clipboard items.\n")
            }
            if quiet {
                let lines = items.map { "\($0.index)\t\($0.shortID)\t\($0.kind)\t\($0.preview)" }
                return PastoCLIResult(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n")
            }
            return PastoCLIResult(exitCode: 0, stdout: renderItemsTable(items))

        case .pinboardsList:
            let boards = response.pinboards ?? []
            if boards.isEmpty {
                return PastoCLIResult(exitCode: 0, stdout: quiet ? "" : "No Pinboards configured.\n")
            }
            if quiet {
                let lines = boards.map { "\($0.index)\t\($0.shortID)\t\($0.colorHex)\t\($0.itemCount)\t\($0.name)" }
                return PastoCLIResult(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n")
            }
            var out = pad("#", 4) + pad("ID", 10) + pad("COLOR", 10) + pad("ITEMS", 7) + "NAME\n"
            for b in boards {
                out += pad("\(b.index)", 4)
                    + pad(b.shortID, 10)
                    + pad(b.colorHex, 10)
                    + pad("\(b.itemCount)", 7)
                    + b.name + "\n"
            }
            return PastoCLIResult(exitCode: 0, stdout: out)

        case .status:
            guard let s = response.status else {
                return PastoCLIResult(exitCode: 0, stdout: response.message.map { $0 + "\n" } ?? "")
            }
            var lines = [
                "Pasto Status",
                "  Backend:        \(s.backendMode) (\(s.appRunning ? "Pasto.app running" : "offline fallback"))",
                "  Capture:        \(s.isPaused ? "paused" : "active")",
                "  Items:          \(s.itemCount) (\(s.pinnedCount) pinned across \(s.pinboardCount) pinboards)",
                "  Paste Stack:    \(s.stackActive ? "active" : "inactive") (\(s.stackCount) queued)",
                "  Plain Text:     \(s.plainTextMode ? "on" : "off")",
                "  Accessibility:  \(s.accessibilityTrusted ? "granted" : "not granted")",
                "  MCP HTTP:       \(s.mcpHTTPEndpoint ?? "disabled")",
                "  Socket:         \(s.socketPath)",
                "  Store:          \(s.storePath)"
            ]
            return PastoCLIResult(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n")

        case .stackStatus, .stackPush, .stackPop, .stackPasteAll, .stackUndo, .stackClear, .stackReverse, .stackStart, .stackStop:
            var out = ""
            if let msg = response.message {
                out += msg + "\n"
            }
            if let stack = response.stack {
                if request.command == .stackStatus {
                    out += "Paste Stack: \(stack.isActive ? "active" : "inactive") (\(stack.items.count) item(s))\n"
                }
                if !stack.items.isEmpty {
                    out += renderItemsTable(stack.items)
                }
            }
            return PastoCLIResult(exitCode: 0, stdout: out)

        default:
            if quiet, let item = response.item {
                return PastoCLIResult(exitCode: 0, stdout: "\(item.shortID)\n")
            }
            let msg = response.message ?? "OK"
            if let item = response.item {
                return PastoCLIResult(exitCode: 0, stdout: "\(msg) [\(item.shortID)]\n")
            }
            return PastoCLIResult(exitCode: 0, stdout: "\(msg)\n")
        }
    }

    private static func renderItemsTable(_ items: [PastoItemDTO]) -> String {
        var out = pad("#", 4)
            + pad("ID", 10)
            + pad("KIND", 7)
            + pad("PINBOARDS", 18)
            + pad("APP", 12)
            + pad("AGE", 6)
            + "PREVIEW\n"

        for item in items {
            let boardsLabel: String
            if item.pinboards.isEmpty {
                boardsLabel = item.isPinned ? "★" : "-"
            } else {
                boardsLabel = item.pinboards.joined(separator: ",").truncated(to: 16)
            }
            let appLabel = (item.sourceAppName ?? "-").truncated(to: 10)
            let ageLabel = item.createdAt.pasteCompactTimeString
            out += pad("\(item.index)", 4)
                + pad(item.shortID, 10)
                + pad(item.kind, 7)
                + pad(boardsLabel, 18)
                + pad(appLabel, 12)
                + pad(ageLabel, 6)
                + item.preview + "\n"
        }
        return out
    }

    private static func pad(_ text: String, _ width: Int) -> String {
        if text.count >= width {
            return String(text.prefix(width - 1)) + " "
        }
        return text + String(repeating: " ", count: width - text.count)
    }
}

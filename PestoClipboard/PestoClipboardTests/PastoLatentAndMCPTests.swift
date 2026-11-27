import AppKit
import Foundation
import KeyboardShortcuts
import Testing
@testable import Pesto_Clipboard

@MainActor
struct PastoLatentAndMCPTests {

    private func makeManager() -> ClipboardHistoryManager {
        ClipboardHistoryManager(
            persistenceController: PersistenceController(inMemory: true),
            maxItems: 200
        )
    }

    // MARK: - Latent #1: Paste Stack Custom Join Separators & CLI Undo

    @Test func pasteStackSupportsJoinModesAndCLIUndo() {
        let manager = makeManager()
        let stack = PasteStackManager()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.pasto.stack.\(UUID().uuidString)"))
        let exec = PastoCommandExecutor(
            historyManager: manager,
            pasteStackManager: stack,
            clipboardMonitor: nil,
            pasteboard: pasteboard,
            backendMode: "ipc",
            socketPath: "/tmp/pasto-stack.sock",
            storePath: ":memory:"
        )

        _ = exec.execute(PastoIPCRequest(command: .addText, text: "Alpha", noClipboard: true))
        _ = exec.execute(PastoIPCRequest(command: .addText, text: "Beta", noClipboard: true))
        _ = exec.execute(PastoIPCRequest(command: .addText, text: "Gamma", noClipboard: true))

        // Global order newest first: 1=Gamma, 2=Beta, 3=Alpha -> push in order 3, 2, 1
        _ = exec.execute(PastoIPCRequest(command: .stackPush, targets: ["3", "2", "1"]))
        #expect(stack.items.map(\.displayText) == ["Alpha", "Beta", "Gamma"])

        // Pop 1 ("Alpha") then undo via CLI!
        let popped = exec.execute(PastoIPCRequest(command: .stackPop))
        #expect(popped.item?.textContent == "Alpha")
        #expect(stack.items.count == 2)

        let undone = exec.execute(PastoIPCRequest(command: .stackUndo))
        #expect(undone.ok == true)
        #expect(stack.items.map(\.displayText) == ["Alpha", "Beta", "Gamma"])

        // Join all with comma preset via CLI
        let joinedResp = exec.execute(PastoIPCRequest(command: .stackPasteAll, separator: "comma"))
        #expect(joinedResp.ok == true)
        #expect(pasteboard.string(forType: .string) == "Alpha, Beta, Gamma")
        #expect(stack.items.isEmpty)

        // Verify Markdown bullet join helper directly
        #expect(PasteStackJoinSeparator.markdownList.join(["One", "Two"]) == "- One\n- Two")
    }

    // MARK: - Latent #2: Recently Used vs Date Added Sort Order (Preserves createdAt)

    @Test func sortOrderSwitchesBetweenRecentlyUsedAndDateAddedPreservingCreatedAt() {
        let originalSort = SettingsManager.shared.sortOrder
        defer { SettingsManager.shared.sortOrder = originalSort }

        SettingsManager.shared.sortOrder = .recentlyUsed
        let manager = makeManager()

        let older = manager.addTextItem("First copied", rtfData: nil, sourceApp: nil)!
        let oldCreatedDate = Date().addingTimeInterval(-3600)
        older.createdAt = oldCreatedDate
        older.lastUsedAt = oldCreatedDate

        let newer = manager.addTextItem("Second copied", rtfData: nil, sourceApp: nil)!
        let newCreatedDate = Date().addingTimeInterval(-60)
        newer.createdAt = newCreatedDate
        newer.lastUsedAt = newCreatedDate
        try? manager.viewContext.save()
        manager.fetchItems()

        #expect(manager.items.map(\.textContent) == ["Second copied", "First copied"])

        // Re-using `older` moves it to top in Recently Used mode WITHOUT mutating createdAt!
        manager.moveToTop(older)
        #expect(older.createdAt == oldCreatedDate)
        #expect(manager.items.map(\.textContent) == ["First copied", "Second copied"])

        // Switching to Date Added restores strict chronological capture order!
        SettingsManager.shared.sortOrder = .dateAdded
        manager.fetchItems()
        #expect(manager.items.map(\.textContent) == ["Second copied", "First copied"])
    }

    // MARK: - Latent #3: Multi-Format HTML / PDF / Vector Badges & Specific Format Copy

    @Test func multiFormatBadgesAndSpecificUTICopyWorkEndToEnd() {
        let manager = makeManager()
        let htmlBytes = Data("<b>Hello Pasto</b>".utf8)
        let rtfAttr = NSAttributedString(string: "Hello Pasto")
        let rtfBytes = try? rtfAttr.data(
            from: NSRange(location: 0, length: rtfAttr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )

        let item = manager.addTextItem("Hello Pasto", rtfData: rtfBytes, htmlData: htmlBytes, sourceApp: nil)!
        let labels = item.availableFormatBadges.map(\.label)
        #expect(labels.contains("HTML"))
        #expect(labels.contains("RTF"))
        #expect(labels.contains("TXT"))

        let targetPB = NSPasteboard(name: NSPasteboard.Name("com.pasto.uti.\(UUID().uuidString)"))
        let wroteHTML = PasteHelper.writeSpecificFormat(uti: "HTML", from: item, to: targetPB)
        #expect(wroteHTML == true)
        #expect(targetPB.data(forType: .html) == htmlBytes)
        #expect(targetPB.data(forType: .rtf) == nil)
    }

    // MARK: - Latent #4 & #5: External File/Image Drops onto Pinboards, Header Subtitle & Pinned Filter

    @Test func externalFileAndImageDropsPinDirectlyAndCardHeaderShowsSourceApp() throws {
        let manager = makeManager()
        let board = manager.createPinboard(name: "Assets", colorHex: PinboardColor.mint.rawValue)

        let tmpFile = URL(fileURLWithPath: "/tmp/pasto-drop-\(UUID().uuidString.prefix(6)).txt")
        try "dropped file payload".write(to: tmpFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        #expect(TopBarView.handleFileDrop(urls: [tmpFile], onto: board, in: manager) == true)
        #expect(board.items?.count == 1)

        let img = NSImage(size: NSSize(width: 48, height: 48), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let png = img.pngData()!
        #expect(TopBarView.handleImageDrop(imageData: png, onto: board, in: manager) == true)
        #expect(board.items?.count == 2)

        // Source app subtitle helper
        let subtitle = PasteCardView.headerSubtitle(sourceAppName: "Xcode", createdAt: Date(), isCompact: false)
        #expect(subtitle.hasPrefix("Xcode · "))

        // Pinned filter chip state in HistoryViewModel
        let monitor = ClipboardMonitor(historyManager: manager)
        let vm = HistoryViewModel(historyManager: manager, clipboardMonitor: monitor)
        vm.showStarredOnly = true
        #expect(vm.hasActiveFilters == true)
        vm.clearAllFilters()
        #expect(vm.showStarredOnly == false)
    }

    // MARK: - Unformatted Paste Global Shortcut & Menu-Bar Popover Settings

    @Test func plainTextShortcutAndMenuBarPopoverSettingsPersist() {
        let origPopover = SettingsManager.shared.menuBarClickOpensPopoverList
        let origPlainHK = SettingsManager.shared.plainTextPasteShortcutEnabled
        defer {
            SettingsManager.shared.menuBarClickOpensPopoverList = origPopover
            SettingsManager.shared.plainTextPasteShortcutEnabled = origPlainHK
        }

        SettingsManager.shared.menuBarClickOpensPopoverList = true
        SettingsManager.shared.plainTextPasteShortcutEnabled = true
        #expect(UserDefaults.standard.bool(forKey: "menuBarClickOpensPopoverList") == true)
        #expect(UserDefaults.standard.bool(forKey: "plainTextPasteShortcutEnabled") == true)
        #expect(KeyboardShortcuts.Name.pastePlainText.rawValue == "pastePlainText")
    }

    // MARK: - Pasto MCP JSON-RPC 2.0 Server (Tools, Multimodal Image + OCR, Resources)

    @Test func mcpServerHandlesInitializeToolsMultimodalImagesAndResources() throws {
        let tempDir = URL(fileURLWithPath: "/tmp/pasto-mcp-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketURL = tempDir.appendingPathComponent("pasto.sock")
        let storeURL = tempDir.appendingPathComponent("Pasto.sqlite")
        setenv("PASTO_STORE_PATH", storeURL.path, 1)
        defer { unsetenv("PASTO_STORE_PATH") }

        // 1. Initialize handshake
        let initReply = PastoMCPServer.handleJSONRPCMessage(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}"#,
            socketURL: socketURL
        )
        #expect(initReply?.contains("\"pasto-mcp\"") == true)

        // 2. Notification produces nil response
        let notifReply = PastoMCPServer.handleJSONRPCMessage(
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            socketURL: socketURL
        )
        #expect(notifReply == nil)

        // 3. Tools list
        let listTools = PastoMCPServer.handleJSONRPCMessage(
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            socketURL: socketURL
        )!
        #expect(listTools.contains("\"clipboard_get\""))
        #expect(listTools.contains("\"clipboard_search\""))

        // 4. Add text snippet into a Pinboard via MCP tool call
        let addSnippet = PastoMCPServer.handleJSONRPCMessage(
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"clipboard_add","arguments":{"text":"SELECT count(*) FROM events;","title":"Events Query","pinboard":"SQL","createPinboard":true,"noClipboard":true}}}"#,
            socketURL: socketURL
        )!
        #expect(addSnippet.contains("\"isError\":false"))
        #expect(addSnippet.contains("Events Query"))

        // 5. Add an image file and verify `clipboard_get` returns a multimodal `"type":"image"` block!
        let imgURL = tempDir.appendingPathComponent("bug.png")
        let sampleImg = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.systemRed.setFill()
            rect.fill()
            return true
        }
        try sampleImg.pngData()!.write(to: imgURL)

        let addImgCall = """
        {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"clipboard_add","arguments":{"imagePath":"\(imgURL.path)","title":"UI Bug","noClipboard":true}}}
        """
        let addImgResp = PastoMCPServer.handleJSONRPCMessage(addImgCall, socketURL: socketURL)!
        #expect(addImgResp.contains("\"isError\":false"))

        let getImgResp = PastoMCPServer.handleJSONRPCMessage(
            #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"clipboard_get","arguments":{"target":"1"}}}"#,
            socketURL: socketURL
        )!
        #expect(getImgResp.contains("\"type\":\"image\""))
        #expect(getImgResp.contains("\"mimeType\":\"image/png\""))

        // 6. Read Pinboard MCP Resource
        let readBoard = PastoMCPServer.handleJSONRPCMessage(
            #"{"jsonrpc":"2.0","id":6,"method":"resources/read","params":{"uri":"pasto://pinboard/SQL"}}"#,
            socketURL: socketURL
        )!
        #expect(readBoard.contains("SELECT count(*) FROM events;"))
    }

    @Test func mcpStreamableHTTPServerHandlesPostNotificationsSSEGetAndOriginSecurityEndToEnd() async throws {
        let parsedCLI = try PastoCLIParser.parse(arguments: ["mcp", "--http", "--port", "19900", "--host", "0.0.0.0"])
        #expect(parsedCLI == .mcp(httpMode: true, host: "0.0.0.0", port: 19900, socketPathOverride: nil))

        let manager = makeManager()
        let stack = PasteStackManager()
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        let exec = PastoCommandExecutor(
            historyManager: manager,
            pasteStackManager: stack,
            clipboardMonitor: nil,
            pasteboard: pb,
            backendMode: "ipc",
            socketPath: "/tmp/pasto-http-test.sock",
            storePath: ":memory:"
        )
        _ = exec.execute(PastoIPCRequest(command: .addText, text: "Streamable HTTP Clipboard Payload", title: "Tunnel Test", noClipboard: true))

        let httpServer = PastoMCPHTTPServer(
            host: "127.0.0.1",
            port: 0,
            dispatcher: { req in exec.execute(req) }
        )
        try httpServer.start()
        defer { httpServer.stop() }

        #expect(httpServer.isRunning)
        #expect(httpServer.port > 0)
        let mcpURL = URL(string: httpServer.endpointURLString)!
        let healthURL = URL(string: "http://127.0.0.1:\(httpServer.port)/health")!

        // 1. GET /health -> 200 OK
        let (healthData, healthResp) = try await URLSession.shared.data(from: healthURL)
        #expect((healthResp as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(data: healthData, encoding: .utf8)?.contains("streamable-http") == true)

        // 2. POST /mcp initialize (Streamable HTTP 2025-03-26) -> 200 OK + Mcp-Session-Id + MCP-Protocol-Version
        var initReq = URLRequest(url: mcpURL)
        initReq.httpMethod = "POST"
        initReq.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        initReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        initReq.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#.utf8)

        let (initData, initResp) = try await URLSession.shared.data(for: initReq)
        let initHTTP = initResp as! HTTPURLResponse
        #expect(initHTTP.statusCode == 200)
        #expect(initHTTP.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2025-03-26")
        #expect(initHTTP.value(forHTTPHeaderField: "Mcp-Session-Id") != nil)
        #expect(String(data: initData, encoding: .utf8)?.contains("\"2025-03-26\"") == true)

        // 3. POST /mcp notifications/initialized -> 202 Accepted with empty body
        var notifReq = URLRequest(url: mcpURL)
        notifReq.httpMethod = "POST"
        notifReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        notifReq.httpBody = Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)

        let (notifData, notifResp) = try await URLSession.shared.data(for: notifReq)
        #expect((notifResp as? HTTPURLResponse)?.statusCode == 202)
        #expect(notifData.isEmpty)

        // 4. Stateless POST /mcp tools/call (no Bearer token, no session ID required — simulating reconnect over SSH/Tailscale tunnel!)
        var toolReq = URLRequest(url: mcpURL)
        toolReq.httpMethod = "POST"
        toolReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        toolReq.httpBody = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"clipboard_get","arguments":{"target":"1"}}}"#.utf8)

        let (toolData, toolResp) = try await URLSession.shared.data(for: toolReq)
        #expect((toolResp as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(data: toolData, encoding: .utf8)?.contains("Streamable HTTP Clipboard Payload") == true)

        // 5. SSE-only Accept header returns text/event-stream framing
        var sseReq = URLRequest(url: mcpURL)
        sseReq.httpMethod = "POST"
        sseReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        sseReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        sseReq.httpBody = Data(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#.utf8)

        let (sseData, sseResp) = try await URLSession.shared.data(for: sseReq)
        let sseHTTP = sseResp as! HTTPURLResponse
        #expect(sseHTTP.statusCode == 200)
        #expect(sseHTTP.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true)
        #expect(String(data: sseData, encoding: .utf8)?.hasPrefix("event: message\ndata: ") == true)

        // 6. GET /mcp -> 405 Method Not Allowed per Streamable HTTP spec
        var getReq = URLRequest(url: mcpURL)
        getReq.httpMethod = "GET"
        let (_, getResp) = try await URLSession.shared.data(for: getReq)
        #expect((getResp as? HTTPURLResponse)?.statusCode == 405)

        // 7. Browser Origin DNS-rebinding check -> 403 Forbidden for external webpage Origin
        var evilReq = URLRequest(url: mcpURL)
        evilReq.httpMethod = "POST"
        evilReq.setValue("https://attacker.example.com", forHTTPHeaderField: "Origin")
        evilReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        evilReq.httpBody = Data(#"{"jsonrpc":"2.0","id":4,"method":"ping"}"#.utf8)

        let (_, evilResp) = try await URLSession.shared.data(for: evilReq)
        #expect((evilResp as? HTTPURLResponse)?.statusCode == 403)
    }

    // MARK: - In-App Update Checker & Context Menu Integration

    @Test func semanticVersionComparisonAndGitHubReleaseEvaluationAndMenuBarUpdateItems() throws {
        #expect(SemanticVersion("v0.5.4")! < SemanticVersion("0.5.5")!)
        #expect(SemanticVersion("0.5.9")! < SemanticVersion("0.5.10")!)
        #expect(SemanticVersion("0.5") == SemanticVersion("0.5.0"))
        #expect(SemanticVersion("0.5.5-nightly.abc")! < SemanticVersion("0.5.5")!)

        let sampleReleaseJSON = Data("""
        {
          "tag_name": "v0.6.0",
          "name": "Pasto v0.6.0",
          "body": "### What's New\\n- Faster search",
          "html_url": "https://github.com/Skeptomenos/pasto/releases/tag/v0.6.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "Pasto-0.6.0.dmg",
              "browser_download_url": "https://github.com/Skeptomenos/pasto/releases/download/v0.6.0/Pasto-0.6.0.dmg",
              "size": 5890000,
              "digest": "sha256:abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789"
            }
          ]
        }
        """.utf8)

        let detected = try UpdateManager.evaluateReleasePayload(
            data: sampleReleaseJSON,
            currentVersion: SemanticVersion("0.5.5")!
        )
        #expect(detected?.version == SemanticVersion("0.6.0"))
        #expect(detected?.dmgAssetName == "Pasto-0.6.0.dmg")
        #expect(detected?.sha256Hex == "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789")

        // When current version is already >= remote tag, returns nil (up to date)
        let upToDate = try UpdateManager.evaluateReleasePayload(
            data: sampleReleaseJSON,
            currentVersion: SemanticVersion("0.6.0")!
        )
        #expect(upToDate == nil)

        // Verify right-click menu bar context menu contains Check for Updates & versioned About item
        let manager = makeManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let statusController = StatusBarController(historyManager: manager, clipboardMonitor: monitor)
        let menuTitles = statusController.buildContextMenu().items.map(\.title)
        #expect(menuTitles.contains("Check for Updates..."))
        #expect(menuTitles.contains { $0.hasPrefix("Version ") })
    }
}

import AppKit
import Foundation
import Testing
@testable import Pesto_Clipboard

@MainActor
struct PastoCLITests {

    private func makeIsolatedContext() -> (
        manager: ClipboardHistoryManager,
        stack: PasteStackManager,
        monitor: ClipboardMonitor,
        pasteboard: NSPasteboard,
        executor: PastoCommandExecutor
    ) {
        let manager = ClipboardHistoryManager(
            persistenceController: PersistenceController(inMemory: true),
            maxItems: 200
        )
        let stack = PasteStackManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.pasto.tests.\(UUID().uuidString)"))
        let executor = PastoCommandExecutor(
            historyManager: manager,
            pasteStackManager: stack,
            clipboardMonitor: monitor,
            pasteboard: pasteboard,
            backendMode: "ipc",
            socketPath: "/tmp/pasto-unit.sock",
            storePath: ":memory:"
        )
        return (manager, stack, monitor, pasteboard, executor)
    }

    // MARK: - Brand & Menu Bar Icon Asset Verification

    @Test func pastoAppIconAndMenuBarTemplateIconsExistInBundle() {
        let activeIcon = NSImage(named: NSImage.Name("MenuBarIcon"))
        let pausedIcon = NSImage(named: NSImage.Name("MenuBarIconPaused"))
        let appIcon = NSImage(named: NSImage.Name("AppIcon"))

        #expect(activeIcon != nil)
        #expect(pausedIcon != nil)
        #expect(appIcon != nil)
        #expect(activeIcon?.isTemplate == true)
        #expect(pausedIcon?.isTemplate == true)
    }

    // MARK: - CLI Argument Parser Tests

    @Test func parserHandlesAddFromArgsStdinImageAndFiles() throws {
        let argParsed = try PastoCLIParser.parse(
            arguments: ["add", "SELECT * FROM users;", "-t", "Users SQL", "-p", "Snippets", "--create", "--no-clipboard"]
        )
        guard case .execute(let req1, let json1, _, _, _, _, _) = argParsed else {
            Issue.record("Expected execute invocation")
            return
        }
        #expect(json1 == false)
        #expect(req1.command == .addText)
        #expect(req1.text == "SELECT * FROM users;")
        #expect(req1.title == "Users SQL")
        #expect(req1.pinboard == "Snippets")
        #expect(req1.createPinboardIfMissing == true)
        #expect(req1.noClipboard == true)

        // Stdin fallback when positional text is omitted
        let stdinParsed = try PastoCLIParser.parse(
            arguments: ["add", "--json", "--plain"],
            stdinReader: { "piped from stdin" }
        )
        guard case .execute(let req2, let json2, _, _, _, _, _) = stdinParsed else {
            Issue.record("Expected execute invocation")
            return
        }
        #expect(json2 == true)
        #expect(req2.command == .addText)
        #expect(req2.text == "piped from stdin")
        #expect(req2.plainText == true)

        // Image and file modes
        let imgParsed = try PastoCLIParser.parse(arguments: ["add", "--image", "/tmp/sample.png", "-t", "Diagram"])
        if case .execute(let imgReq, _, _, _, _, _, _) = imgParsed {
            #expect(imgReq.command == .addImage)
            #expect(imgReq.imagePath == "/tmp/sample.png")
            #expect(imgReq.title == "Diagram")
        } else {
            Issue.record("Expected image add request")
        }

        let fileParsed = try PastoCLIParser.parse(arguments: ["add", "-f", "/tmp/a.txt", "-f", "/tmp/b.txt"])
        if case .execute(let fileReq, _, _, _, _, _, _) = fileParsed {
            #expect(fileReq.command == .addFiles)
            #expect(fileReq.filePaths == ["/tmp/a.txt", "/tmp/b.txt"])
        } else {
            Issue.record("Expected file add request")
        }
    }

    @Test func parserHandlesSearchPinboardsCopyPasteAndSafetyChecks() throws {
        let searchParsed = try PastoCLIParser.parse(
            arguments: ["search", "auth token", "--kind", "code", "--app", "Ghostty", "--since", "week", "-n", "10", "-q"]
        )
        guard case .execute(let sReq, _, let quiet, _, _, _, _) = searchParsed else {
            Issue.record("Expected search invocation")
            return
        }
        #expect(quiet == true)
        #expect(sReq.command == .search)
        #expect(sReq.query == "auth token")
        #expect(sReq.kindFilter == "code")
        #expect(sReq.appFilter == "Ghostty")
        #expect(sReq.sinceFilter == "week")
        #expect(sReq.limit == 10)

        // Clear without --yes throws safety error
        #expect(throws: PastoCLIParseError.self) {
            _ = try PastoCLIParser.parse(arguments: ["clear"])
        }

        let clearConfirmed = try PastoCLIParser.parse(arguments: ["clear", "--include-pinned", "--yes"])
        if case .execute(let clearReq, _, _, _, _, _, _) = clearConfirmed {
            #expect(clearReq.command == .clear)
            #expect(clearReq.includePinned == true)
        } else {
            Issue.record("Expected clear request")
        }
    }

    // MARK: - Command Executor End-to-End Semantics

    @Test func executorSupportsAddSearchOrganizeCopyAndStackWorkflows() {
        let ctx = makeIsolatedContext()
        let exec = ctx.executor

        // 1. Create Pinboards & add diverse items
        let boardResp = exec.execute(PastoIPCRequest(command: .pinboardCreate, title: "Work", color: "indigo"))
        #expect(boardResp.ok == true)
        #expect(boardResp.pinboard?.colorHex == PinboardColor.indigo.rawValue)

        let codeText = """
        func greetUser(name: String) -> String {
            return "Hello, \\(name)"
        }
        """
        let add1 = exec.execute(PastoIPCRequest(
            command: .addText,
            text: codeText,
            title: "Swift Greeter",
            pinboard: "Work"
        ))
        #expect(add1.ok == true)
        #expect(add1.item?.kind == "code")
        #expect(add1.item?.pinboards == ["Work"])
        #expect(ctx.pasteboard.string(forType: .string) == codeText)
        #expect(ctx.pasteboard.types?.contains(ClipboardMonitor.pestoPasteboardType) == true)

        let add2 = exec.execute(PastoIPCRequest(
            command: .addText,
            text: "#FF453A",
            noClipboard: true
        ))
        #expect(add2.ok == true)
        #expect(add2.item?.kind == "color")
        #expect(add2.item?.color?.hex == "#FF453A")
        // Previous clipboard preserved because noClipboard == true
        #expect(ctx.pasteboard.string(forType: .string) == codeText)

        // 2. Search & filter by kind and pinboard
        let colorList = exec.execute(PastoIPCRequest(command: .list, kindFilter: "color"))
        #expect(colorList.ok == true)
        #expect(colorList.items?.count == 1)
        #expect(colorList.items?.first?.index == 1) // #FF453A is newest (index 1)

        let workList = exec.execute(PastoIPCRequest(command: .list, pinboard: "work"))
        #expect(workList.ok == true)
        #expect(workList.items?.count == 1)
        #expect(workList.items?.first?.customTitle == "Swift Greeter")
        #expect(workList.items?.first?.index == 2) // Global history index preserved!

        // 3. Copy by short ID prefix moves item 2 back to top and writes to pasteboard
        let greeterShortID = add1.item!.shortID
        let copyResp = exec.execute(PastoIPCRequest(command: .copy, targets: [greeterShortID], plainText: true))
        #expect(copyResp.ok == true)
        #expect(ctx.manager.items.first?.customTitle == "Swift Greeter")

        // 4. Rename, unpin, and delete
        let renameResp = exec.execute(PastoIPCRequest(command: .rename, targets: ["1"], title: "Updated Greeter"))
        #expect(renameResp.ok == true)
        #expect(renameResp.item?.customTitle == "Updated Greeter")

        let unpinResp = exec.execute(PastoIPCRequest(command: .unpin, targets: ["1"], pinboard: "Work"))
        #expect(unpinResp.ok == true)
        #expect(unpinResp.item?.isPinned == false)

        // 5. Paste Stack push -> reverse -> pop
        let pushResp = exec.execute(PastoIPCRequest(command: .stackPush, targets: ["1", "2"]))
        #expect(pushResp.ok == true)
        #expect(pushResp.stack?.isActive == true)
        #expect(pushResp.stack?.items.count == 2)

        _ = exec.execute(PastoIPCRequest(command: .stackReverse))
        let popResp = exec.execute(PastoIPCRequest(command: .stackPop))
        #expect(popResp.ok == true)
        #expect(popResp.item?.textContent == "#FF453A")
        #expect(ctx.pasteboard.string(forType: .string) == "#FF453A")

        // 6. Delete item 2
        let delResp = exec.execute(PastoIPCRequest(command: .delete, targets: ["2"]))
        #expect(delResp.ok == true)
        #expect(ctx.manager.items.count == 1)
    }

    // MARK: - Option A Live Unix Socket IPC + Automatic Core Data Fallback Test

    @Test func optionAIPCRoundTripAndOfflineFallbackAgainstSQLiteStore() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp/pasto-ipc-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketURL = tempDir.appendingPathComponent("pasto.sock")
        let storeURL = tempDir.appendingPathComponent("Pasto.sqlite")

        setenv("PASTO_STORE_PATH", storeURL.path, 1)
        setenv("PASTO_SOCKET_PATH", socketURL.path, 1)
        defer {
            unsetenv("PASTO_STORE_PATH")
            unsetenv("PASTO_SOCKET_PATH")
        }

        let persistence = PersistenceController(inMemory: false)
        let liveManager = ClipboardHistoryManager(persistenceController: persistence, maxItems: 100)
        let testPasteboard = NSPasteboard(name: NSPasteboard.Name("com.pasto.ipc.\(UUID().uuidString)"))
        let liveExecutor = PastoCommandExecutor(
            historyManager: liveManager,
            pasteStackManager: PasteStackManager(),
            clipboardMonitor: nil,
            pasteboard: testPasteboard,
            backendMode: "ipc",
            socketPath: socketURL.path,
            storePath: storeURL.path
        )

        let server = PastoIPCServer(socketURL: socketURL) { request in
            liveExecutor.execute(request)
        }
        try server.start()
        #expect(server.isRunning == true)

        // Verify owner-only 0600 socket permissions
        let attrs = try FileManager.default.attributesOfItem(atPath: socketURL.path)
        if let perms = attrs[.posixPermissions] as? NSNumber {
            #expect((perms.intValue & 0o777) == 0o600)
        }

        // Send IPC requests on detached tasks while MainActor suspends naturally at `await`
        let statusResp = try await Task.detached {
            try PastoIPCClient.send(PastoIPCRequest(command: .status), socketURL: socketURL)
        }.value

        let addResp = try await Task.detached {
            try PastoIPCClient.send(
                PastoIPCRequest(
                    command: .addText,
                    text: "Live socket item",
                    title: "Socket Card",
                    pinboard: "SocketBoard",
                    createPinboardIfMissing: true,
                    noClipboard: true
                ),
                socketURL: socketURL
            )
        }.value

        #expect(statusResp.ok == true)
        #expect(statusResp.status?.backendMode == "ipc")
        #expect(addResp.ok == true)
        #expect(liveManager.items.first?.textContent == "Live socket item")
        #expect(liveManager.pinboards.first?.name == "SocketBoard")

        // Stop the live server to simulate Pasto.app not running -> test Option A SQLite fallback!
        server.stop()
        try await Task.sleep(nanoseconds: 50_000_000)

        let fallbackStatus = PastoCLIRunner.run(arguments: ["status", "--json", "--socket", socketURL.path])
        #expect(fallbackStatus.exitCode == 0)
        #expect(fallbackStatus.stdout.contains("\"direct-sqlite\""))

        let getOffline = PastoCLIRunner.run(arguments: ["get", "1", "--raw", "--socket", socketURL.path])
        #expect(getOffline.exitCode == 0)
        #expect(getOffline.stdout == "Live socket item")

        // Detach SQLite stores cleanly before temp directory cleanup
        for store in persistence.container.persistentStoreCoordinator.persistentStores {
            try? persistence.container.persistentStoreCoordinator.remove(store)
        }
    }
}

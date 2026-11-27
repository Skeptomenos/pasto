import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?
    private var clipboardMonitor: ClipboardMonitor?
    private var historyManager: ClipboardHistoryManager?
    private var ipcExecutor: PastoCommandExecutor?
    private var ipcServer: PastoIPCServer?
    private var mcpHTTPServer: PastoMCPHTTPServer?
    private var cancellables = Set<AnyCancellable>()

    private static var isRunningTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || env["XCTestSessionIdentifier"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.isRunningTests {
            return
        }

        let args = Set(CommandLine.arguments)
        let isDemoShowcase = args.contains("--demo-showcase")

        if args.contains("--demo-dark") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        } else if args.contains("--demo-light") {
            NSApp.appearance = NSAppearance(named: .aqua)
        }

        // Initialize Core Data and services (use isolated in-memory store for demo showcase)
        if isDemoShowcase {
            historyManager = ClipboardHistoryManager(
                persistenceController: PersistenceController(inMemory: true),
                maxItems: 500
            )
            seedDemoShowcaseContent(into: historyManager!, args: args)
        } else {
            historyManager = ClipboardHistoryManager.shared
            historyManager?.seedDefaultPinboardsIfNeeded()
        }

        SettingsManager.shared.configure(historyManager: historyManager!)
        clipboardMonitor = ClipboardMonitor(historyManager: historyManager!)
        _ = SourceAppHelper.shared
        AccessibilityHelper.onPermissionMissingForPaste = {
            AccessibilityPermissionGuideController.shared.showGuide(triggeredByPasteAttempt: true)
        }

        // Initialize status bar & bottom Paste drawer
        statusBarController = StatusBarController(
            historyManager: historyManager!,
            clipboardMonitor: clipboardMonitor!
        )

        // Bind Paste Stack panel & events
        setupPasteStackBindings()

        if !isDemoShowcase {
            clipboardMonitor?.startMonitoring()
            historyManager?.startAutoDeleteTimer()
            startCLIIPCServer()
            setupMCPHTTPServerBindings()
            setupUpdateCheckerBindings()
        }

        setupGlobalHotkeys()

        print("✨ Pasto started - use Cmd+Shift+V to open")

        if isDemoShowcase || args.contains("--open-drawer") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.statusBarController?.showPanel()
                self?.applyDemoInteractiveModes(args: args)
            }
        } else if !SettingsManager.shared.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                OnboardingWindowController.shared.showOnboarding()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        UpdateManager.shared.stopAutomaticChecks()
        mcpHTTPServer?.stop()
        PastoMCPHTTPStatusStore.shared.isRunning = false
        PastoMCPHTTPStatusStore.shared.activeEndpoint = nil
        ipcServer?.stop()
        clipboardMonitor?.stopMonitoring()
        historyManager?.stopAutoDeleteTimer()
    }

    private func startCLIIPCServer() {
        guard let historyManager else { return }
        let socketURL = PastoSocketPaths.defaultSocketURL()
        let executor = PastoCommandExecutor(
            historyManager: historyManager,
            pasteStackManager: .shared,
            clipboardMonitor: clipboardMonitor,
            backendMode: "ipc",
            socketPath: socketURL.path,
            storePath: PersistenceController.storeURL().path,
            targetAppProvider: { [weak self] in
                self?.statusBarController?.targetApplication
            },
            drawerControl: { [weak self] shouldShow in
                if shouldShow {
                    self?.statusBarController?.showPanel()
                } else {
                    self?.statusBarController?.hidePanel()
                }
            }
        )
        self.ipcExecutor = executor

        let server = PastoIPCServer(socketURL: socketURL) { [weak executor] request in
            guard let executor else {
                return .failure("Pasto IPC executor unavailable")
            }
            return executor.execute(request)
        }
        do {
            try server.start()
            self.ipcServer = server
        } catch {
            print("⚠️ Failed to start Pasto CLI IPC socket server: \(error.localizedDescription)")
        }
    }

    private func setupMCPHTTPServerBindings() {
        syncMCPHTTPServer()

        Publishers.Merge3(
            SettingsManager.shared.$mcpHTTPServerEnabled.removeDuplicates().dropFirst().map { _ in () },
            SettingsManager.shared.$mcpHTTPPort.removeDuplicates().dropFirst().map { _ in () },
            SettingsManager.shared.$mcpHTTPAllowRemote.removeDuplicates().dropFirst().map { _ in () }
        )
        .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.syncMCPHTTPServer()
        }
        .store(in: &cancellables)
    }

    private func syncMCPHTTPServer() {
        mcpHTTPServer?.stop()
        mcpHTTPServer = nil

        let settings = SettingsManager.shared
        let statusStore = PastoMCPHTTPStatusStore.shared

        guard settings.mcpHTTPServerEnabled else {
            statusStore.isRunning = false
            statusStore.activeEndpoint = nil
            statusStore.lastError = nil
            return
        }

        let bindHost = settings.mcpHTTPAllowRemote ? "0.0.0.0" : "127.0.0.1"
        let port = settings.mcpHTTPPort
        let socketURL = PastoSocketPaths.defaultSocketURL()
        let executor = self.ipcExecutor

        let server = PastoMCPHTTPServer(
            host: bindHost,
            port: port,
            socketURL: socketURL,
            dispatcher: executor.map { exec in
                { [weak exec] req in
                    guard let exec else { return .failure("Pasto executor unavailable") }
                    return exec.execute(req)
                }
            }
        )

        do {
            try server.start()
            self.mcpHTTPServer = server
            statusStore.isRunning = true
            statusStore.bindHost = bindHost
            statusStore.boundPort = server.port
            statusStore.activeEndpoint = server.endpointURLString
            statusStore.lastError = nil
        } catch {
            statusStore.isRunning = false
            statusStore.activeEndpoint = nil
            statusStore.lastError = error.localizedDescription
            print("⚠️ Failed to start Pasto MCP Streamable HTTP server: \(error.localizedDescription)")
        }
    }

    private func setupUpdateCheckerBindings() {
        UpdateManager.shared.startAutomaticChecksIfEnabled()

        SettingsManager.shared.$checkForUpdatesAutomatically
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { enabled in
                if enabled {
                    UpdateManager.shared.startAutomaticChecksIfEnabled()
                } else {
                    UpdateManager.shared.stopAutomaticChecks()
                }
            }
            .store(in: &cancellables)
    }

    private func setupGlobalHotkeys() {
        KeyboardShortcuts.onKeyDown(for: .openHistory) { [weak self] in
            self?.statusBarController?.handleGlobalHotkey()
        }
        KeyboardShortcuts.onKeyDown(for: .openPasteStack) {
            PasteStackPanelController.shared.toggle()
        }
        KeyboardShortcuts.onKeyDown(for: .pastePlainText) { [weak self] in
            self?.performGlobalPlainTextPaste()
        }

        // Only hold the OS-level Carbon shortcut when the optional feature is enabled
        syncPlainTextShortcutRegistration(enabled: SettingsManager.shared.plainTextPasteShortcutEnabled)
        SettingsManager.shared.$plainTextPasteShortcutEnabled
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                self?.syncPlainTextShortcutRegistration(enabled: enabled)
            }
            .store(in: &cancellables)
    }

    private func syncPlainTextShortcutRegistration(enabled: Bool) {
        if enabled {
            KeyboardShortcuts.enable(.pastePlainText)
        } else {
            KeyboardShortcuts.disable(.pastePlainText)
        }
    }

    func performGlobalPlainTextPaste() {
        guard SettingsManager.shared.plainTextPasteShortcutEnabled else { return }

        let pasteboard = NSPasteboard.general
        let rawText = pasteboard.string(forType: .string)
            ?? historyManager?.items.first?.displayText
        guard let text = rawText, !text.isEmpty else { return }

        PasteHelper.writePlainText(text, to: pasteboard)
        let targetApp = statusBarController?.dismissPanelForPaste()
            ?? statusBarController?.dismissMiniPopoverForPaste()
            ?? SourceAppHelper.shared.resolveTargetApplication()

        if SettingsManager.shared.soundEffectsEnabled {
            NSSound(named: "Pop")?.play()
        }

        PasteHelper.activateAndSimulatePaste(targetApp: targetApp)
    }

    private func setupPasteStackBindings() {
        PasteStackPanelController.shared.bind { [weak self] in
            self?.statusBarController?.targetApplication
        }

        AppEventBus.shared.publisher(for: .togglePasteStack)
            .receive(on: DispatchQueue.main)
            .sink {
                PasteStackPanelController.shared.toggle()
            }
            .store(in: &cancellables)

        PasteStackManager.shared.$isActive
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { active in
                if active && !PasteStackPanelController.shared.isVisible {
                    PasteStackPanelController.shared.show()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Optional Demo Showcase Mode (Hermetic In-Memory Verification)

    private func seedDemoShowcaseContent(into manager: ClipboardHistoryManager, args: Set<String>) {
        let linksBoard = manager.createPinboard(name: "Useful Links", colorHex: PinboardColor.red.rawValue)
        let notesBoard = manager.createPinboard(name: "Important Notes", colorHex: PinboardColor.yellow.rawValue)
        let emailBoard = manager.createPinboard(name: "Email Templates", colorHex: PinboardColor.green.rawValue)
        let codeBoard = manager.createPinboard(name: "Code Snippets", colorHex: PinboardColor.blue.rawValue)

        let safariApp = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari", bundlePath: "/Applications/Safari.app", colorHex: "#0A84FF")
        let notesApp = SourceAppInfo(bundleID: "com.apple.Notes", name: "Notes", bundlePath: "/System/Applications/Notes.app", colorHex: "#EEB516")
        let photosApp = SourceAppInfo(bundleID: "com.apple.Photos", name: "Photos", bundlePath: "/System/Applications/Photos.app", colorHex: "#F23B3B")
        let xcodeApp = SourceAppInfo(bundleID: "com.apple.dt.Xcode", name: "Xcode", bundlePath: "/Applications/Xcode.app", colorHex: "#147EFB")
        let finderApp = SourceAppInfo(bundleID: "com.apple.finder", name: "Finder", bundlePath: "/System/Library/CoreServices/Finder.app", colorHex: "#007AFF")
        let messagesApp = SourceAppInfo(bundleID: "com.apple.MobileSMS", name: "Messages", bundlePath: "/System/Applications/Messages.app", colorHex: "#32C759")

        // 1. File card (oldest, appears right-most)
        let docItem = manager.addFileItem(
            urls: [URL(fileURLWithPath: "/System/Applications/Notes.app")],
            sourceApp: finderApp
        )
        docItem.createdAt = Date().addingTimeInterval(-14_400)

        // 2. Color swatch card
        if let colorItem = manager.addTextItem("#5856D6", rtfData: nil, sourceApp: safariApp) {
            colorItem.createdAt = Date().addingTimeInterval(-7_200)
            manager.addItem(colorItem, to: notesBoard)
        }

        // 3. Code snippet card
        let swiftSnippet = """
        @MainActor
        struct PasteDrawer: View {
          @State var board: Pinboard?

          var body: some View {
            CardCarouselView()
              .padding(.bottom, 12)
          }
        }
        """
        if let codeItem = manager.addTextItem(swiftSnippet, rtfData: nil, sourceApp: xcodeApp) {
            codeItem.createdAt = Date().addingTimeInterval(-3_600)
            manager.addItem(codeItem, to: codeBoard)
        }

        // 4. Generated vibrant gradient artwork Image card
        let artSize = NSSize(width: 800, height: 600)
        let artImage = NSImage(size: artSize, flipped: false) { rect in
            let gradient = NSGradient(colors: [
                NSColor(srgbRed: 0.98, green: 0.36, blue: 0.28, alpha: 1.0),
                NSColor(srgbRed: 0.99, green: 0.68, blue: 0.22, alpha: 1.0),
                NSColor(srgbRed: 0.22, green: 0.52, blue: 0.96, alpha: 1.0)
            ])
            gradient?.draw(in: rect, angle: 35)
            NSColor.white.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: NSRect(x: 180, y: 110, width: 440, height: 380)).fill()
            return true
        }
        if let png = artImage.pngData() {
            let thumb = ThumbnailGenerator.generateThumbnail(from: png, maxSize: Constants.cardThumbnailMaxSize)
            let imgItem = manager.addImageItem(imageData: png, thumbnailData: thumb, sourceApp: photosApp)
            imgItem.imageWidth = 2400
            imgItem.imageHeight = 1800
            imgItem.createdAt = Date().addingTimeInterval(-1_800)
        }

        // 5. Rich Note Text card
        let noteBody = """
        Friday Product Design Sync

        Keep everything you copy organized across Pinboards. Use Power Search (⌘F) to filter by Link, Image, Code, or Source App, and press Space for Quick Look.
        """
        if let textItem = manager.addTextItem(noteBody, rtfData: nil, sourceApp: notesApp) {
            textItem.createdAt = Date().addingTimeInterval(-420)
            manager.addItem(textItem, to: notesBoard)
            manager.addItem(textItem, to: emailBoard)
        }

        // 6. Link card with rich hero preview (newest, appears left-most!)
        let mapPreview = NSImage(size: NSSize(width: 640, height: 360), flipped: false) { rect in
            NSColor(srgbRed: 0.88, green: 0.95, blue: 0.89, alpha: 1.0).setFill()
            rect.fill()
            NSColor(srgbRed: 0.68, green: 0.86, blue: 0.96, alpha: 1.0).setFill()
            NSBezierPath(rect: NSRect(x: 420, y: 0, width: 220, height: 360)).fill()
            NSColor.white.setStroke()
            let road = NSBezierPath()
            road.lineWidth = 14
            road.move(to: NSPoint(x: 0, y: 80))
            road.line(to: NSPoint(x: 640, y: 290))
            road.move(to: NSPoint(x: 140, y: 360))
            road.line(to: NSPoint(x: 390, y: 0))
            road.stroke()
            NSColor(srgbRed: 0.98, green: 0.52, blue: 0.14, alpha: 1.0).setFill()
            NSBezierPath(ovalIn: NSRect(x: 288, y: 148, width: 44, height: 44)).fill()
            return true
        }
        if let linkItem = manager.addTextItem("https://bluebottlecoffee.com/us/eng/cafes", rtfData: nil, sourceApp: messagesApp) {
            linkItem.linkTitle = "Blue Bottle Coffee — San Francisco"
            linkItem.linkPreviewData = mapPreview.jpegData(compressionQuality: 0.85)
            linkItem.createdAt = Date().addingTimeInterval(-12)
            manager.addItem(linkItem, to: linksBoard)
        }

        try? manager.viewContext.save()
        manager.fetchItems()
        manager.fetchPinboards()
    }

    private func applyDemoInteractiveModes(args: Set<String>) {
        let cmdArgs = CommandLine.arguments
        if args.contains("--demo-search") {
            AppEventBus.shared.focusSearch()
        }
        if args.contains("--demo-quicklook") {
            AppEventBus.shared.toggleQuickLook()
        }
        if args.contains("--demo-stack"), let items = historyManager?.items {
            PasteStackManager.shared.startStack(with: Array(items.prefix(3)))
            PasteStackPanelController.shared.show()
        }
        if args.contains("--demo-settings") {
            PreferencesWindowController.shared.showPreferences()
        }

        if let exportIdx = cmdArgs.firstIndex(of: "--export-screenshots"),
           exportIdx + 1 < cmdArgs.count {
            let outputDir = cmdArgs[exportIdx + 1]
            let prefix = args.contains("--demo-dark") ? "dark" : "light"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                self?.exportLiveWindowSnapshots(to: outputDir, prefix: prefix)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func exportLiveWindowSnapshots(to directory: String, prefix: String) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: directory, withIntermediateDirectories: true)

        func snapshot(_ window: NSWindow?, name: String) {
            guard let window, let contentView = window.contentView else { return }
            contentView.layoutSubtreeIfNeeded()
            let bounds = contentView.bounds
            guard bounds.width > 10, bounds.height > 10,
                  let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
            contentView.cacheDisplay(in: bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                let url = URL(fileURLWithPath: directory).appendingPathComponent("\(prefix)-\(name).png")
                try? png.write(to: url)
            }
        }

        snapshot(statusBarController?.drawerWindow, name: "drawer")
        snapshot(QuickLookWindowController.shared.previewWindow, name: "quicklook")
        snapshot(PasteStackPanelController.shared.stackWindow, name: "pastestack")
        snapshot(PreferencesWindowController.shared.preferencesWindow, name: "settings")
    }
}

// MARK: - Keyboard Shortcuts

extension KeyboardShortcuts.Name {
    static let openHistory = Self("openHistory", default: .init(.v, modifiers: [.command, .shift]))
    static let openPasteStack = Self("openPasteStack", default: .init(.c, modifiers: [.command, .shift]))
    static let pastePlainText = Self("pastePlainText", default: .init(.v, modifiers: [.command, .shift, .option]))
}

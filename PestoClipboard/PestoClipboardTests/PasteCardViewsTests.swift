import AppKit
import CoreData
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Pesto_Clipboard

@MainActor
struct PasteCardViewsTests {

    private func createEnvironment() -> (ClipboardHistoryManager, ClipboardMonitor, HistoryViewModel) {
        let manager = ClipboardHistoryManager(
            persistenceController: PersistenceController(inMemory: true),
            maxItems: 200
        )
        let monitor = ClipboardMonitor(historyManager: manager)
        let viewModel = HistoryViewModel(historyManager: manager, clipboardMonitor: monitor)
        return (manager, monitor, viewModel)
    }

    // MARK: - Text & Rich Text Formatting Tests

    @Test func highlightsPlainTextSearchMatchesCaseInsensitively() {
        let highlighted = PasteCardTextFormatter.highlightedPlainText(
            "Paste extends system clipboard capacity for macOS",
            searchQuery: "CLIPBOARD",
            colorScheme: .light
        )

        #expect(String(highlighted.characters) == "Paste extends system clipboard capacity for macOS")

        let highlightedRuns = highlighted.runs.filter { $0.backgroundColor != nil }
        #expect(highlightedRuns.count == 1)
        if let firstRun = highlightedRuns.first {
            #expect(String(highlighted[firstRun.range].characters) == "clipboard")
        }
    }

    @Test func normalizesUnreadableRichTextColorsAndPreservesLegibleColors() {
        let raw = NSMutableAttributedString(string: "Dark text and Accent text")
        raw.addAttribute(.foregroundColor, value: NSColor.black, range: NSRange(location: 0, length: 9))
        raw.addAttribute(
            .foregroundColor,
            value: NSColor(srgbRed: 0.2, green: 0.8, blue: 0.4, alpha: 1.0),
            range: NSRange(location: 14, length: 6)
        )
        raw.addAttribute(.backgroundColor, value: NSColor.yellow, range: NSRange(location: 0, length: raw.length))

        let normalized = PasteCardTextFormatter.normalizedRichText(
            from: raw,
            colorScheme: .dark,
            fontSize: 12.5,
            searchQuery: "Accent"
        )

        #expect(String(normalized.characters) == "Dark text and Accent text")

        // "Dark text" had unreadable black color in dark mode -> foregroundColor stripped
        if let darkRange = normalized.range(of: "Dark text") {
            #expect(normalized[darkRange].appKit.foregroundColor == nil)
        } else {
            Issue.record("Expected 'Dark text' range")
        }

        // "Accent" kept its green color and received search highlight background
        if let accentRange = normalized.range(of: "Accent") {
            #expect(normalized[accentRange].appKit.foregroundColor != nil)
            #expect(normalized[accentRange].appKit.backgroundColor != nil)
        } else {
            Issue.record("Expected 'Accent' range")
        }
    }

    @Test func formatsCharacterCodeAndPathMetadata() {
        #expect(PasteCardTextFormatter.characterCountLabel(1) == "1 character")
        #expect(PasteCardTextFormatter.characterCountLabel(175) == "175 characters")

        let multiLineCode = "struct Foo {\n    let x = 1\n}"
        #expect(PasteCardTextFormatter.codeMetadataLabel(for: multiLineCode).contains("3 lines"))
        #expect(PasteCardTextFormatter.codeMetadataLabel(for: "brew install xcodegen") == "21 characters")

        let homeFile = URL(fileURLWithPath: NSHomeDirectory() + "/Documents/Specs/roadmap.pdf")
        #expect(PasteCardTextFormatter.shortenedParentPath(for: homeFile) == "~/Documents/Specs")

        #expect(PasteCardTextFormatter.domainMonogram(for: "pasteapp.io", fallbackURL: nil) == "P")
        #expect(PasteCardTextFormatter.domainMonogram(for: nil, fallbackURL: "") == "L")
    }

    // MARK: - Drag Session & NSItemProvider Tests

    @Test func dragSessionTracksDraggedItemAndBuildsTypeSpecificProviders() {
        let (manager, _, _) = createEnvironment()

        // 1. Plain text
        let textItem = manager.addTextItem("Hello Paste", rtfData: nil, sourceApp: nil)!
        let textDecorator = ClipboardItemDecorator(item: textItem)
        let textProvider = PasteDragSession.makeItemProvider(for: textDecorator)
        #expect(PasteDragSession.draggedItem?.id == textItem.id)
        #expect(textProvider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier))

        // 2. RTF item registers both RTF and plain text
        let attr = NSAttributedString(string: "Formatted")
        let rtfData = try! attr.data(
            from: NSRange(location: 0, length: attr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let rtfItem = manager.addTextItem("Formatted", rtfData: rtfData, sourceApp: nil)!
        let rtfDecorator = ClipboardItemDecorator(item: rtfItem)
        let rtfProvider = PasteDragSession.makeItemProvider(for: rtfDecorator)
        #expect(PasteDragSession.draggedItem?.id == rtfItem.id)
        #expect(rtfProvider.hasItemConformingToTypeIdentifier(UTType.rtf.identifier))
        #expect(rtfProvider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier))

        // 3. Image item registers image representation and still sets PasteDragSession.draggedItem
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.systemBlue.set()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 32, height: 32))
        image.unlockFocus()
        let pngData = image.pngData()!
        let imageItem = manager.addImageItem(imageData: pngData, thumbnailData: pngData, sourceApp: nil)
        let imageDecorator = ClipboardItemDecorator(item: imageItem)
        let imageProvider = PasteDragSession.makeItemProvider(for: imageDecorator)
        #expect(PasteDragSession.draggedItem?.id == imageItem.id)
        #expect(imageProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier))

        // 4. File item registers file URL representation
        let fileURL = URL(fileURLWithPath: "/tmp/paste-card-test.txt")
        let fileItem = manager.addFileItem(urls: [fileURL], sourceApp: nil)
        let fileDecorator = ClipboardItemDecorator(item: fileItem)
        let fileProvider = PasteDragSession.makeItemProvider(for: fileDecorator)
        #expect(PasteDragSession.draggedItem?.id == fileItem.id)
        #expect(fileProvider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
    }

    // MARK: - Context Menu Capability Tests

    @Test func contextMenuCapabilitiesMatchItemTypes() {
        let (manager, _, _) = createEnvironment()

        let textItem = manager.addTextItem("Plain note", rtfData: nil, sourceApp: nil)!
        let linkItem = manager.addTextItem("https://pasteapp.io", rtfData: nil, sourceApp: nil)!
        let colorItem = manager.addTextItem("#FF453A", rtfData: nil, sourceApp: nil)!
        let imageItem = manager.addImageItem(imageData: Data([0x89, 0x50, 0x4E, 0x47]), thumbnailData: nil, sourceApp: nil)
        let fileItem = manager.addFileItem(urls: [URL(fileURLWithPath: "/tmp/spec.pdf")], sourceApp: nil)

        #expect(CardContextMenu.supportsPlainTextPaste(for: textItem))
        #expect(CardContextMenu.supportsPlainTextPaste(for: linkItem))
        #expect(CardContextMenu.supportsPlainTextPaste(for: colorItem))
        #expect(!CardContextMenu.supportsPlainTextPaste(for: imageItem))
        #expect(!CardContextMenu.supportsPlainTextPaste(for: fileItem))

        #expect(CardContextMenu.supportsEdit(for: textItem))
        #expect(!CardContextMenu.supportsEdit(for: imageItem))
        #expect(!CardContextMenu.supportsEdit(for: fileItem))

        #expect(CardContextMenu.canOpenLink(for: linkItem))
        #expect(!CardContextMenu.canOpenLink(for: textItem))

        #expect(CardContextMenu.canRevealInFinder(for: fileItem))
        #expect(!CardContextMenu.canRevealInFinder(for: textItem))

        let dotImage = CardContextMenu.pinboardDotImage(color: .systemRed)
        #expect(dotImage.size == NSSize(width: 10, height: 10))
        #expect(!dotImage.isTemplate)
    }

    // MARK: - SwiftUI Card Hosting Smoke Tests

    @Test func hostsAllSixPasteCardKindsAndCarouselWithoutCrashing() {
        let (manager, _, viewModel) = createEnvironment()

        let items: [ClipboardItem] = [
            manager.addTextItem("Remember to review the Q3 product roadmap", rtfData: nil, sourceApp: nil)!,
            manager.addTextItem("https://pasteapp.io/mac", rtfData: nil, sourceApp: nil)!,
            manager.addTextItem("#5856D6", rtfData: nil, sourceApp: nil)!,
            manager.addTextItem("struct AppView: View {\n    var body: some View { EmptyView() }\n}", rtfData: nil, sourceApp: nil)!,
            manager.addImageItem(imageData: Data([0x89, 0x50, 0x4E, 0x47]), thumbnailData: nil, sourceApp: nil),
            manager.addFileItem(urls: [URL(fileURLWithPath: "/tmp/backup.zip")], sourceApp: nil)
        ]

        for (idx, item) in items.enumerated() {
            let decorator = ClipboardItemDecorator(item: item)
            let cardView = PasteCardView(
                decorator: decorator,
                index: idx + 1,
                isSelected: idx == 0,
                isCompact: idx % 2 == 1,
                searchQuery: "roadmap",
                onSelect: {},
                onActivate: {}
            )
            let host = NSHostingView(rootView: cardView)
            host.frame = NSRect(x: 0, y: 0, width: 240, height: 260)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width > 0)
        }

        let carouselHost = NSHostingView(
            rootView: CardCarouselView(viewModel: viewModel, isCompact: false, onDismiss: {})
        )
        carouselHost.frame = NSRect(x: 0, y: 0, width: 900, height: 260)
        carouselHost.layoutSubtreeIfNeeded()
        #expect(viewModel.filteredDecorators.count == 6)
    }

    // MARK: - Double-Click Card to Paste & Focus-Restoration Tests

    @Test func doubleClickPastesIntoTargetAppEvenWhenAutoPasteIsDisabledAndSingleClickDoesNotScroll() {
        let (manager, _, viewModel) = createEnvironment()
        let testPB = NSPasteboard.withUniqueName()
        defer { testPB.releaseGlobally() }
        viewModel.pasteboard = testPB

        let first = manager.addTextItem("Older Snippet", rtfData: nil, sourceApp: nil)!
        first.createdAt = Date().addingTimeInterval(-60)
        let second = manager.addTextItem("Newest Snippet", rtfData: nil, sourceApp: nil)!
        second.createdAt = Date()
        try? manager.viewContext.save()
        manager.fetchItems()

        // Disable pasteAutomatically to verify explicit double-click still pastes!
        let oldAutoPaste = viewModel.settings.pasteAutomatically
        let oldPlainMode = viewModel.settings.plainTextMode
        defer {
            viewModel.settings.pasteAutomatically = oldAutoPaste
            viewModel.settings.plainTextMode = oldPlainMode
        }
        viewModel.settings.pasteAutomatically = false
        viewModel.settings.plainTextMode = false

        var preparedCount = 0
        var dismissedCount = 0
        var simulatedTargets: [NSRunningApplication?] = []
        let expectedApp = NSWorkspace.shared.runningApplications.first {
            !SourceAppHelper.isCurrentProcess($0) && !$0.isTerminated
        }

        viewModel.onPrepareForPaste = {
            preparedCount += 1
            return expectedApp
        }
        viewModel.pasteSimulator = { app in
            simulatedTargets.append(app)
        }

        let initialScrollTrigger = viewModel.selectionScrollTrigger

        // 1. Single-click on card at index 1 selects immediately without scrolling or pasting
        let didPasteOnFirstClick = viewModel.handleCardClick(
            at: 1,
            now: 100.0,
            doubleClickInterval: 0.5,
            eventClickCount: 1,
            onDismiss: { dismissedCount += 1 }
        )
        #expect(!didPasteOnFirstClick)
        #expect(viewModel.selectedIndex == 1)
        #expect(viewModel.selectionScrollTrigger == initialScrollTrigger)
        #expect(dismissedCount == 0)
        #expect(simulatedTargets.isEmpty)

        // 2. Second click on SAME card within doubleClickInterval pastes into target app!
        let didPasteOnSecondClick = viewModel.handleCardClick(
            at: 1,
            now: 100.18,
            doubleClickInterval: 0.5,
            eventClickCount: 2,
            onDismiss: { dismissedCount += 1 }
        )
        #expect(didPasteOnSecondClick)
        #expect(preparedCount == 1)
        #expect(dismissedCount == 1)
        #expect(simulatedTargets.count == 1)
        #expect(simulatedTargets.first??.processIdentifier == expectedApp?.processIdentifier)
        #expect(testPB.string(forType: .string) == "Older Snippet")
        #expect(manager.items.first?.id == first.id)

        // 3. Third rapid click (triple-click) does NOT paste a second time
        let didPasteOnThirdClick = viewModel.handleCardClick(
            at: 0,
            now: 100.28,
            doubleClickInterval: 0.5,
            eventClickCount: 3,
            onDismiss: { dismissedCount += 1 }
        )
        #expect(!didPasteOnThirdClick)
        #expect(simulatedTargets.count == 1)
    }

    @Test func rapidClicksAcrossDifferentCardsOrExpiredIntervalDoNotMisfireAsDoubleClick() {
        let (manager, _, viewModel) = createEnvironment()
        let testPB = NSPasteboard.withUniqueName()
        defer { testPB.releaseGlobally() }
        viewModel.pasteboard = testPB

        let itemA = manager.addTextItem("Card A", rtfData: nil, sourceApp: nil)!
        itemA.createdAt = Date()
        let itemB = manager.addTextItem("Card B", rtfData: nil, sourceApp: nil)!
        itemB.createdAt = Date().addingTimeInterval(-30)
        try? manager.viewContext.save()
        manager.fetchItems()

        var pasteCount = 0
        viewModel.pasteSimulator = { _ in pasteCount += 1 }

        // Click Card A at t=10.0, then Card B at t=10.12 (even if macOS coalesced eventClickCount == 2)
        #expect(!viewModel.handleCardClick(at: 0, now: 10.0, doubleClickInterval: 0.5, eventClickCount: 1, onDismiss: {}))
        #expect(viewModel.selectedIndex == 0)
        #expect(!viewModel.handleCardClick(at: 1, now: 10.12, doubleClickInterval: 0.5, eventClickCount: 2, onDismiss: {}))
        #expect(viewModel.selectedIndex == 1)
        #expect(pasteCount == 0)

        // Click Card B again AFTER doubleClickInterval expired -> selects only, no paste
        #expect(!viewModel.handleCardClick(at: 1, now: 10.80, doubleClickInterval: 0.5, eventClickCount: 1, onDismiss: {}))
        #expect(pasteCount == 0)

        // Shift + double-click forces plain text paste (strips RTF)
        let attr = NSAttributedString(
            string: "Styled Text",
            attributes: [.foregroundColor: NSColor.systemRed]
        )
        let rtfData = try! attr.data(
            from: NSRange(location: 0, length: attr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let rtfItem = manager.addTextItem("Styled Text", rtfData: rtfData, sourceApp: nil)!
        rtfItem.createdAt = Date().addingTimeInterval(10)
        try? manager.viewContext.save()
        manager.fetchItems()

        #expect(!viewModel.handleCardClick(at: 0, now: 20.0, doubleClickInterval: 0.5, eventClickCount: 1, asPlainText: true, onDismiss: {}))
        #expect(viewModel.handleCardClick(at: 0, now: 20.15, doubleClickInterval: 0.5, eventClickCount: 2, asPlainText: true, onDismiss: {}))
        #expect(pasteCount == 1)
        #expect(testPB.string(forType: .string) == "Styled Text")
        #expect(testPB.data(forType: .rtf) == nil)
    }

    @Test func floatingPanelHideForPasteReleasesWindowImmediatelyAndPasteHelperPromptsPermission() async throws {
        let panel = FloatingPanel(contentView: Color.clear.frame(width: 400, height: 220))
        panel.showPanel()
        #expect(panel.isVisible)

        // hidePanelForPaste must synchronously order out the window at t=0ms (no 120ms animation race)
        _ = panel.hidePanelForPaste()
        #expect(!panel.isVisible)
        #expect(SourceAppHelper.isCurrentProcess(NSRunningApplication.current))

        // Verify PasteHelper prompts permission when AXIsProcessTrusted is false
        var didPromptPermission = false
        var didPostKeystroke = false
        PasteHelper.activateAndSimulatePaste(
            targetApp: nil,
            delay: 0.01,
            hasPermission: { false },
            requestPermission: { didPromptPermission = true },
            activateApp: { _ in },
            postKeystroke: { didPostKeystroke = true }
        )
        #expect(didPromptPermission)
        #expect(!didPostKeystroke)

        // Verify PasteHelper activates external app and posts Cmd+V when permission is granted
        var activatedPID: pid_t?
        let externalApp = NSWorkspace.shared.runningApplications.first {
            !SourceAppHelper.isCurrentProcess($0) && !$0.isTerminated
        }
        PasteHelper.activateAndSimulatePaste(
            targetApp: externalApp,
            delay: 0.01,
            hasPermission: { true },
            requestPermission: { Issue.record("Should not request permission when already granted") },
            activateApp: { app in activatedPID = app.processIdentifier },
            postKeystroke: { didPostKeystroke = true }
        )
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(activatedPID == externalApp?.processIdentifier)
        #expect(didPostKeystroke)
    }

    @Test func realAppKitMouseDoubleClickThroughHostedPasteCardWithOnDragTriggersDoubleClickPaste() {
        let (manager, _, viewModel) = createEnvironment()
        let testPB = NSPasteboard.withUniqueName()
        defer { testPB.releaseGlobally() }
        viewModel.pasteboard = testPB

        let cardItem = manager.addTextItem("Real Mouse Double Click Payload", rtfData: nil, sourceApp: nil)!
        try? manager.viewContext.save()
        manager.fetchItems()

        var pasteCount = 0
        var dismissCount = 0
        viewModel.pasteSimulator = { _ in pasteCount += 1 }

        let decorator = viewModel.filteredDecorators[0]
        let cardView = PasteCardView(
            decorator: decorator,
            index: 1,
            isSelected: false,
            isCompact: false,
            onCardClick: { forcePlain, clickCount, timestamp in
                viewModel.handleCardClick(
                    at: 0,
                    now: timestamp,
                    eventClickCount: clickCount,
                    asPlainText: forcePlain ? true : nil,
                    onDismiss: { dismissCount += 1 }
                )
            },
            dragItemProvider: {
                PasteDragSession.makeItemProvider(for: decorator)
            }
        )

        let panel = FloatingPanel(contentView: cardView.frame(width: 240, height: 240))
        panel.setFrame(NSRect(x: 100, y: 100, width: 240, height: 240), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()

        let point = NSPoint(x: 120, y: 120)
        let t0 = ProcessInfo.processInfo.systemUptime

        // Dispatch real AppKit Click #1 (clickCount = 1) + Click #2 (clickCount = 2) through NSApp
        for (clickNum, dt) in [(1, 0.0), (2, 0.10)] {
            if let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: point,
                modifierFlags: [],
                timestamp: t0 + dt,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: clickNum * 2,
                clickCount: clickNum,
                pressure: 1.0
            ),
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: point,
                modifierFlags: [],
                timestamp: t0 + dt + 0.02,
                windowNumber: panel.windowNumber,
                context: nil,
                eventNumber: clickNum * 2 + 1,
                clickCount: clickNum,
                pressure: 0.0
            ) {
                NSApp.sendEvent(down)
                NSApp.sendEvent(up)
            }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.orderOut(nil)

        #expect(pasteCount == 1)
        #expect(dismissCount == 1)
        #expect(testPB.string(forType: .string) == "Real Mouse Double Click Payload")
        #expect(cardItem.textContent == "Real Mouse Double Click Payload")
    }

    @Test func openingSettingsFromDrawerKeepsSettingsVisibleAfterDrawerHideAnimationCompletes() async throws {
        let panel = FloatingPanel(contentView: Color.clear.frame(width: 400, height: 220))
        panel.showPanel()
        #expect(panel.isVisible)

        // Simulate clicking "..." -> "Settings..." in TopBarView
        panel.hidePanelImmediately()
        PreferencesWindowController.shared.showPreferences()

        let prefsWindow = PreferencesWindowController.shared.preferencesWindow
        #expect(!panel.isVisible)
        #expect(prefsWindow != nil)
        #expect(prefsWindow?.isVisible == true)
        #expect(prefsWindow?.level == .floating)
        #expect(FloatingPanel.hasOtherVisibleAppWindow(excluding: panel))

        // Wait past NSMenu teardown & drawer hide interval (260ms) to ensure Settings
        // stays visible and floating in the foreground
        try await Task.sleep(nanoseconds: 260_000_000)

        #expect(!panel.isVisible)
        #expect(prefsWindow?.isVisible == true)
        #expect(prefsWindow?.level == .floating)
        #expect(FloatingPanel.hasOtherVisibleAppWindow(excluding: panel))

        prefsWindow?.close()
    }

    @Test func accessibilityPermissionGuideWindowOpensAndStaysInForeground() {
        AccessibilityPermissionGuideController.shared.showGuide(triggeredByPasteAttempt: true)
        let guideWin = AccessibilityPermissionGuideController.shared.guideWindow
        #expect(guideWin != nil)
        #expect(guideWin?.isVisible == true)
        #expect(guideWin?.level == .floating)

        AccessibilityPermissionGuideController.shared.openSystemAccessibilitySettings()
        #expect(guideWin?.level == .normal)

        AccessibilityPermissionGuideController.shared.close()
    }
}

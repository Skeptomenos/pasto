import AppKit
import CoreData
import Testing
@testable import Pesto_Clipboard

@MainActor
struct PasteWorkflowsTests {

    private func createManager(maxItems: Int = 200) -> ClipboardHistoryManager {
        ClipboardHistoryManager(
            persistenceController: PersistenceController(inMemory: true),
            maxItems: maxItems
        )
    }

    // MARK: - Quick Look Metrics & Session Tests

    @Test func quickLookMetricsComputesTextCodeImageColorAndFileStats() {
        let manager = createManager()

        let textItem = manager.addTextItem("Hello world\nSecond line here", rtfData: nil, sourceApp: nil)!
        let textMetrics = QuickLookMetrics.compute(for: textItem)
        #expect(textMetrics.characterCount == 28)
        #expect(textMetrics.wordCount == 5)
        #expect(textMetrics.lineCount == 2)
        #expect(textMetrics.primaryMetric.contains("28"))
        #expect(textMetrics.primaryMetric.contains("5"))
        #expect(textMetrics.primaryMetric.contains("2"))

        let colorItem = manager.addTextItem("#0A84FF", rtfData: nil, sourceApp: nil)!
        let colorMetrics = QuickLookMetrics.compute(for: colorItem)
        #expect(colorMetrics.primaryMetric.contains("#0A84FF"))
        #expect(colorMetrics.primaryMetric.contains("rgb(10, 132, 255)"))

        let linkItem = manager.addTextItem("https://pasteapp.io/mac", rtfData: nil, sourceApp: nil)!
        let linkMetrics = QuickLookMetrics.compute(for: linkItem)
        #expect(linkMetrics.primaryMetric.contains("pasteapp.io/mac"))

        let image = NSImage(size: NSSize(width: 40, height: 24))
        image.lockFocus()
        NSColor.systemBlue.set()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 40, height: 24))
        image.unlockFocus()
        let imgItem = manager.addImageItem(imageData: image.pngData()!, thumbnailData: nil, sourceApp: nil)
        let imgMetrics = QuickLookMetrics.compute(for: imgItem)
        #expect(imgMetrics.byteCount > 0)
        #expect(imgMetrics.primaryMetric.contains("×"))

        let fileItem = manager.addFileItem(urls: [
            URL(fileURLWithPath: "/tmp/a.txt"),
            URL(fileURLWithPath: "/tmp/b.txt")
        ], sourceApp: nil)
        let fileMetrics = QuickLookMetrics.compute(for: fileItem)
        #expect(fileMetrics.primaryMetric.contains("2 files"))
    }

    @Test func quickLookSelectionSyncUpdatesLiveOnArrowNavigation() {
        let manager = createManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let viewModel = HistoryViewModel(historyManager: manager, clipboardMonitor: monitor)

        let first = manager.addTextItem("Item One", rtfData: nil, sourceApp: nil)!
        let second = manager.addTextItem("Item Two", rtfData: nil, sourceApp: nil)!

        // History is newest-first: [second, first]
        viewModel.selectedIndex = 0
        viewModel.toggleQuickLookForSelected()
        #expect(viewModel.itemToPreview?.id == second.id)

        // Arrow right moves selection & live-syncs itemToPreview
        viewModel.moveSelection(by: 1)
        #expect(viewModel.selectedIndex == 1)
        #expect(viewModel.itemToPreview?.id == first.id)

        // Pressing Space again closes Quick Look
        viewModel.toggleQuickLookForSelected()
        #expect(viewModel.itemToPreview == nil)
    }

    // MARK: - Item Modals & Edit Controller Tests

    @Test func renameAndManualTextItemCreationWorkflow() {
        let manager = createManager()
        let snippetsBoard = manager.createPinboard(name: "Snippets", colorHex: PinboardColor.purple.rawValue)

        let created = manager.createManualTextItem(
            title: "Greeting Template",
            text: "Hi team, here is the weekly update.",
            pinboard: snippetsBoard
        )
        #expect(created.customTitle == "Greeting Template")
        #expect(created.textContent == "Hi team, here is the weekly update.")
        #expect(created.isPinned == true)
        #expect(manager.isItem(created, in: snippetsBoard))

        // Rename item
        manager.renameItem(created, newTitle: "Weekly Standup")
        #expect(created.customTitle == "Weekly Standup")

        // Clearing custom title resets to nil
        manager.renameItem(created, newTitle: "   ")
        #expect(created.customTitle == nil)
    }

    @Test func editControllerApplyEditsUpdatesTitleAndPreservesMetadataWhenTextUnchanged() {
        let manager = createManager()
        let rtfPayload = Data("{\\rtf1 Hello}".utf8)
        let item = manager.addTextItem("Original body", rtfData: rtfPayload, sourceApp: nil)!
        #expect(item.rtfData != nil)

        // Editing only title should NOT wipe RTF data
        EditWindowController.applyEdits(
            to: item,
            initialTitle: "",
            newTitle: "My Rich Note",
            initialText: "Original body",
            newText: "Original body",
            historyManager: manager
        )
        #expect(item.customTitle == "My Rich Note")
        #expect(item.rtfData != nil)

        // Editing text updates textContent and custom title together
        EditWindowController.applyEdits(
            to: item,
            initialTitle: "My Rich Note",
            newTitle: "Updated Note",
            initialText: "Original body",
            newText: "Edited body content",
            historyManager: manager
        )
        #expect(item.customTitle == "Updated Note")
        #expect(item.textContent == "Edited body content")
    }

    // MARK: - Paste Stack Workflow Tests

    @Test func pasteStackPanelWorkflowQueueReorderAndUndo() {
        let manager = createManager()
        let stack = PasteStackManager()

        let item1 = manager.addTextItem("Alpha", rtfData: nil, sourceApp: nil)!
        let item2 = manager.addTextItem("Beta", rtfData: nil, sourceApp: nil)!
        let item3 = manager.addTextItem("Gamma", rtfData: nil, sourceApp: nil)!

        stack.startStack(with: [item1, item2, item3])
        #expect(stack.isActive == true)
        #expect(stack.items.map(\.textContent) == ["Alpha", "Beta", "Gamma"])

        // Drag-reorder last item to top
        stack.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(stack.items.map(\.textContent) == ["Gamma", "Alpha", "Beta"])

        // Remove middle item and undo
        stack.removeItem(item1)
        #expect(stack.items.map(\.textContent) == ["Gamma", "Beta"])
        #expect(stack.canUndo == true)

        stack.undo()
        #expect(stack.items.map(\.textContent) == ["Gamma", "Alpha", "Beta"])
        #expect(stack.canUndo == false)

        // Reverse and clear
        stack.reverseOrder()
        #expect(stack.items.map(\.textContent) == ["Beta", "Alpha", "Gamma"])

        stack.clear()
        #expect(stack.items.isEmpty)
        stack.stopStack()
        #expect(stack.isActive == false)
    }

    @Test func pasteStackPanelControllerTargetAppBinding() {
        let controller = PasteStackPanelController.shared
        let currentApp = NSRunningApplication.current
        controller.bind { currentApp }
        #expect(controller.resolveTargetApp() == currentApp)
        controller.bind { nil }
    }

    // MARK: - Preferences & Pinboards Management Tests

    @Test func preferencesContainsAllFivePasteTabs() {
        let tabs = PreferencesView.PreferenceTab.allCases
        #expect(tabs == [.general, .shortcuts, .pinboards, .rulesAndPrivacy, .storage])
        #expect(tabs.count == 5)
    }

    @Test func pinboardSettingsManagementOperations() {
        let manager = createManager()
        let first = manager.createPinboard(name: "Design", colorHex: PinboardColor.pink.rawValue)
        let second = manager.createPinboard(name: "Engineering", colorHex: PinboardColor.blue.rawValue)
        let third = manager.createPinboard(name: "Templates", colorHex: PinboardColor.green.rawValue)

        #expect(manager.pinboards.map(\.name) == ["Design", "Engineering", "Templates"])

        // Recolor & rename
        manager.updatePinboardColor(first, colorHex: PinboardColor.orange.rawValue)
        manager.renamePinboard(first, newName: "Brand Assets")
        #expect(first.name == "Brand Assets")
        #expect(first.pinboardColor == .orange)

        // Move Engineering up to index 0
        manager.movePinboard(from: 1, to: 0)
        #expect(manager.pinboards.map(\.name) == ["Engineering", "Brand Assets", "Templates"])

        // Delete Templates board
        manager.deletePinboard(third)
        #expect(manager.pinboards.map(\.name) == ["Engineering", "Brand Assets"])
        #expect(second.sortOrder == 0)
    }
}

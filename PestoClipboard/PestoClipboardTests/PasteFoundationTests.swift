import Testing
import AppKit
import CoreData
@testable import Pesto_Clipboard

@MainActor
struct PasteFoundationTests {

    private func createManager(maxItems: Int = 200) -> ClipboardHistoryManager {
        ClipboardHistoryManager(
            persistenceController: PersistenceController(inMemory: true),
            maxItems: maxItems
        )
    }

    // MARK: - Color Parser Tests

    @Test func parsesHexColorsAndComputesContrast() {
        let indigo = ColorParser.parse("#5856D6")
        #expect(indigo != nil)
        #expect(indigo?.hex == "#5856D6")
        #expect(indigo?.prefersLightForeground == true)
        #expect(indigo?.rgbString == "rgb(88, 86, 214)")

        let shortYellow = ColorParser.parse("#FF0")
        #expect(shortYellow?.hex == "#FFFF00")
        #expect(shortYellow?.prefersLightForeground == false)

        let rgbCoral = ColorParser.parse("rgb(242, 59, 59)")
        #expect(rgbCoral?.hex == "#F23B3B")
        #expect(rgbCoral?.prefersLightForeground == true)

        let hslGreen = ColorParser.parse("hsl(120, 100%, 50%)")
        #expect(hslGreen?.hex == "#00FF00")

        #expect(ColorParser.parse("Hello #5856D6 world") == nil)
        #expect(ColorParser.parse("#ZZZZZZ") == nil)
    }

    // MARK: - Semantic Card Classification Tests

    @Test func classifiesCardsIntoPasteKinds() {
        let manager = createManager()

        let linkItem = manager.addTextItem("https://pasteapp.io/updates", rtfData: nil, sourceApp: nil)!
        #expect(linkItem.cardKind == .link)
        #expect(linkItem.urlHostDisplay == "pasteapp.io/updates")

        let colorItem = manager.addTextItem("#0A84FF", rtfData: nil, sourceApp: nil)!
        #expect(colorItem.cardKind == .color)
        #expect(colorItem.parsedColor?.hex == "#0A84FF")

        let codeSnippet = """
        struct ContentView: View {
            var body: some View {
                Text("Hello")
            }
        }
        """
        let codeItem = manager.addTextItem(codeSnippet, rtfData: nil, sourceApp: nil)!
        #expect(codeItem.cardKind == .code)

        let plainItem = manager.addTextItem("Remember to buy coffee beans tomorrow morning.", rtfData: nil, sourceApp: nil)!
        #expect(plainItem.cardKind == .text)
    }

    @Test func extractsImageDimensionsOnCreation() {
        let manager = createManager()
        let image = NSImage(size: NSSize(width: 64, height: 48))
        image.lockFocus()
        NSColor.systemOrange.set()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: 64, height: 48))
        image.unlockFocus()

        let png = image.pngData()!
        let item = manager.addImageItem(imageData: png, thumbnailData: nil, sourceApp: nil)

        #expect(item.cardKind == .image)
        #expect(item.imageWidth > 0)
        #expect(item.imageHeight > 0)
        #expect(item.imageDimensionsText != nil)
    }

    // MARK: - Pinboards CRUD & Membership Tests

    @Test func pinboardLifecycleAndMultiBoardMembership() {
        let manager = createManager()
        let linksBoard = manager.createPinboard(name: "Useful Links", colorHex: PinboardColor.red.rawValue)
        let codeBoard = manager.createPinboard(name: "Code Snippets", colorHex: PinboardColor.blue.rawValue)

        #expect(manager.pinboards.count == 2)
        #expect(manager.pinboards[0].name == "Useful Links")
        #expect(manager.pinboards[1].name == "Code Snippets")

        let item = manager.addTextItem("https://github.com/Skeptomenos/pesto-clipboard", rtfData: nil, sourceApp: nil)!
        #expect(item.isPinned == false)

        // Pin to two pinboards simultaneously
        manager.addItem(item, to: linksBoard)
        manager.addItem(item, to: codeBoard)

        #expect(item.isPinned == true)
        #expect(item.sortedPinboards.count == 2)

        // Removing from one pinboard keeps it pinned in the other
        manager.removeItem(item, from: linksBoard)
        #expect(item.isPinned == true)
        #expect(item.sortedPinboards.count == 1)
        #expect(item.sortedPinboards.first == codeBoard)

        // Deleting the last pinboard unpins the item without deleting it from Clipboard History
        manager.deletePinboard(codeBoard)
        #expect(manager.items.contains { $0.id == item.id })
        #expect(item.isPinned == false)
    }

    @Test func deletingSelectedItemInsidePinboardOnlyUnpinsIt() {
        let manager = createManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let viewModel = HistoryViewModel(historyManager: manager, clipboardMonitor: monitor)

        let board = manager.createPinboard(name: "Notes", colorHex: PinboardColor.yellow.rawValue)
        let item = manager.addTextItem("Keep in history", rtfData: nil, sourceApp: nil)!
        manager.addItem(item, to: board)

        viewModel.selectPinboard(board)
        #expect(viewModel.filteredItems.count == 1)

        viewModel.selectedIndex = 0
        viewModel.deleteSelectedItem()

        // Unpinned from the board, but still preserved in main Clipboard History!
        #expect(viewModel.filteredItems.isEmpty)
        viewModel.selectClipboardTab()
        #expect(viewModel.filteredItems.count == 1)
        #expect(viewModel.filteredItems.first?.textContent == "Keep in history")
    }

    // MARK: - Power Search & Smart Filter Tests

    @Test func searchesCustomTitleOCRAndFilenames() {
        let manager = createManager()

        let note = manager.createManualTextItem(title: "Quarterly OKR Template", text: "Objective 1: Ship Paste UI")
        #expect(note.customTitle == "Quarterly OKR Template")

        let imgItem = manager.addImageItem(imageData: Data([0x89, 0x50, 0x4E, 0x47]), thumbnailData: nil, sourceApp: nil)
        manager.applyOCRText(toItemWithID: imgItem.id, ocrText: "Invoice #94821 Total EUR 420")

        let fileItem = manager.addFileItem(urls: [URL(fileURLWithPath: "/tmp/architecture-diagram.pdf")], sourceApp: nil)
        #expect(fileItem.cardKind == .file)

        manager.searchItems(query: "Quarterly")
        #expect(manager.items.count == 1)
        #expect(manager.items.first?.id == note.id)

        manager.searchItems(query: "94821")
        #expect(manager.items.count == 1)
        #expect(manager.items.first?.id == imgItem.id)

        manager.searchItems(query: "architecture-diagram")
        #expect(manager.items.count == 1)
        #expect(manager.items.first?.id == fileItem.id)
    }

    @Test func smartFiltersNarrowByKindAndSourceApp() {
        let manager = createManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let viewModel = HistoryViewModel(historyManager: manager, clipboardMonitor: monitor)

        let safariApp = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari", bundlePath: nil, colorHex: "#0A84FF")
        let notesApp = SourceAppInfo(bundleID: "com.apple.Notes", name: "Notes", bundlePath: nil, colorHex: "#EEB516")

        manager.addTextItem("https://pasteapp.io", rtfData: nil, sourceApp: safariApp)
        manager.addTextItem("Shopping list", rtfData: nil, sourceApp: notesApp)
        manager.addTextItem("#FF375F", rtfData: nil, sourceApp: safariApp)

        #expect(viewModel.availableSourceApps.count == 2)

        viewModel.selectedKindFilter = .link
        #expect(viewModel.filteredItems.count == 1)
        #expect(viewModel.filteredItems.first?.cardKind == .link)

        viewModel.selectedKindFilter = nil
        viewModel.selectedAppFilter = "com.apple.Safari"
        #expect(viewModel.filteredItems.count == 2)

        viewModel.clearAllFilters()
        #expect(viewModel.filteredItems.count == 3)
    }

    // MARK: - Paste Stack Tests

    @Test func pasteStackSupportsQueueReorderReverseAndUndo() {
        let manager = createManager()
        let stack = PasteStackManager()

        let a = manager.addTextItem("First", rtfData: nil, sourceApp: nil)!
        let b = manager.addTextItem("Second", rtfData: nil, sourceApp: nil)!
        let c = manager.addTextItem("Third", rtfData: nil, sourceApp: nil)!

        stack.startStack(with: [a, b, c])
        #expect(stack.isActive == true)
        #expect(stack.items.map(\.textContent) == ["First", "Second", "Third"])

        stack.reverseOrder()
        #expect(stack.items.map(\.textContent) == ["Third", "Second", "First"])

        let popped = stack.popNext()
        #expect(popped?.textContent == "Third")
        #expect(stack.items.count == 2)
        #expect(stack.canUndo == true)

        stack.undo()
        #expect(stack.items.map(\.textContent) == ["Third", "Second", "First"])
    }
}

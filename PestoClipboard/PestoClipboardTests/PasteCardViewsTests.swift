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
}

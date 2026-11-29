import AppKit
import SwiftUI

/// Paste-style right-click context menu for every clipboard card.
struct CardContextMenu: View {
    let item: ClipboardItem
    let index: Int
    @ObservedObject var viewModel: HistoryViewModel
    let onDismiss: () -> Void

    // MARK: - Capability Helpers

    static func supportsPlainTextPaste(for item: ClipboardItem) -> Bool {
        switch item.cardKind {
        case .text, .code, .link, .color:
            return true
        case .image, .file:
            return item.itemType == .text || item.itemType == .rtf
        }
    }

    static func supportsEdit(for item: ClipboardItem) -> Bool {
        item.itemType == .text || item.itemType == .rtf
    }

    static func canOpenLink(for item: ClipboardItem) -> Bool {
        item.urlValue != nil
    }

    static func canRevealInFinder(for item: ClipboardItem) -> Bool {
        item.itemType == .file && !(item.fileURLs?.isEmpty ?? true)
    }

    /// Renders a crisp colored circle swatch icon for Pinboard items inside native macOS menus.
    static func pinboardDotImage(color: NSColor, diameter: CGFloat = 10) -> NSImage {
        let size = NSSize(width: diameter, height: diameter)
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    var body: some View {
        // MARK: Paste & Copy

        Button {
            viewModel.pasteItemAtIndex(index, asPlainText: false, onDismiss: onDismiss)
        } label: {
            Label(viewModel.pasteActionTitle, systemImage: "doc.on.clipboard")
        }

        if Self.supportsPlainTextPaste(for: item) {
            Button {
                viewModel.pasteItemAtIndex(index, asPlainText: true, onDismiss: onDismiss)
            } label: {
                Label("Paste as Plain Text", systemImage: "text.alignleft")
            }
        }

        Button {
            viewModel.copyToClipboard(item)
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }

        let formats = item.availableFormatBadges
        if formats.count >= 2 {
            Menu {
                ForEach(formats) { badge in
                    Button {
                        PasteHelper.writeSpecificFormat(uti: badge.uti, from: item, to: NSPasteboard.general)
                        viewModel.historyManager.moveToTop(item)
                    } label: {
                        let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(badge.byteCount), countStyle: .file)
                        Text("Copy \(badge.label) (\(sizeStr))")
                    }
                }
            } label: {
                Label("Copy Specific Format", systemImage: "square.on.square.dashed")
            }
        }

        Divider()

        // MARK: Edit, Rename & Paste Stack

        if Self.supportsEdit(for: item) {
            Button {
                viewModel.itemToEdit = item
            } label: {
                Label("Edit...", systemImage: "pencil")
            }
        }

        Button {
            viewModel.itemToRename = item
        } label: {
            Label("Rename...", systemImage: "character.cursor.ibeam")
        }

        Button {
            viewModel.addToPasteStack(item)
        } label: {
            Label("Add to Paste Stack", systemImage: "square.stack.3d.up")
        }

        Divider()

        // MARK: Pin Submenu

        Menu {
            ForEach(viewModel.pinboards, id: \.id) { board in
                Toggle(
                    isOn: Binding(
                        get: { item.primaryPinboard == board },
                        set: { _ in viewModel.historyManager.toggleItem(item, in: board) }
                    )
                ) {
                    Label {
                        Text(board.name)
                    } icon: {
                        Image(nsImage: Self.pinboardDotImage(color: board.nsColor))
                    }
                }
            }

            if let assignedBoard = item.primaryPinboard {
                Divider()
                Button {
                    viewModel.historyManager.clearItemCategory(item)
                } label: {
                    Label("Remove from \"\(assignedBoard.name)\"", systemImage: "pin.slash")
                }
            }

            if !viewModel.pinboards.isEmpty {
                Divider()
            }

            Button {
                viewModel.presentCreatePinboard(with: item)
            } label: {
                Label("Create Pinboard...", systemImage: "plus")
            }
        } label: {
            Label("Pin", systemImage: item.primaryPinboard != nil ? "pin.fill" : "pin")
        }

        Divider()

        // MARK: Preview & External Actions

        Button {
            viewModel.itemToPreview = item
        } label: {
            Label("Quick Look", systemImage: "eye")
        }

        if let url = item.urlValue {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                Label("Open Link", systemImage: "safari")
            }
        }

        if Self.canRevealInFinder(for: item), let urls = item.fileURLs {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
        }

        Divider()

        // MARK: Remove / Delete

        if let activeBoard = viewModel.selectedPinboard {
            Button {
                viewModel.historyManager.removeItem(item, from: activeBoard)
            } label: {
                Label("Remove from \"\(activeBoard.name)\"", systemImage: "pin.slash")
            }

            Button(role: .destructive) {
                viewModel.historyManager.deleteItem(item)
            } label: {
                Label("Delete Permanently", systemImage: "trash")
            }
        } else {
            Button(role: .destructive) {
                viewModel.historyManager.deleteItem(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

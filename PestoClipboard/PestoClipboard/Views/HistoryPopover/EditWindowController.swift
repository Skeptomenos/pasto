import AppKit
import SwiftUI

// MARK: - Edit Window Controller

class EditWindowController {
    static let shared = EditWindowController()

    private var editWindow: NSWindow?
    private var editWindowDelegate: EditWindowDelegate?

    private init() {}

    @MainActor
    func showEditWindow(for item: ClipboardItem, historyManager: ClipboardHistoryManager) {
        editWindow?.close()
        editWindow = nil
        editWindowDelegate = nil

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 360),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Edit Clipboard Item")
        window.minSize = NSSize(width: 400, height: 260)
        window.isReleasedWhenClosed = false
        window.level = .floating

        let delegate = EditWindowDelegate { [weak self] in
            self?.editWindow = nil
            self?.editWindowDelegate = nil
        }
        window.delegate = delegate
        editWindowDelegate = delegate

        let initialTitle = item.customTitle ?? ""
        let initialText = item.textContent ?? ""

        let editView = EditItemView(
            initialTitle: initialTitle,
            initialText: initialText,
            onSave: { newTitle, newText in
                Self.applyEdits(
                    to: item,
                    initialTitle: initialTitle,
                    newTitle: newTitle,
                    initialText: initialText,
                    newText: newText,
                    historyManager: historyManager
                )
            },
            onClose: { [weak self] in
                self?.editWindow?.close()
            }
        )

        window.contentView = NSHostingView(rootView: editView)
        window.center()
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.perform(inModes: [.default]) { [weak window] in
            MainActor.assumeIsolated {
                guard let window, window.isVisible else { return }
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }

        editWindow = window
    }

    @MainActor
    static func applyEdits(
        to item: ClipboardItem,
        initialTitle: String,
        newTitle: String,
        initialText: String,
        newText: String,
        historyManager: ClipboardHistoryManager
    ) {
        let normalizedInitial = initialTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNew = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        if normalizedNew != normalizedInitial {
            historyManager.renameItem(item, newTitle: normalizedNew.isEmpty ? nil : normalizedNew)
        }
        if newText != initialText {
            historyManager.updateTextContent(item, newText: newText)
        }
    }
}

// MARK: - Edit Window Delegate

private class EditWindowDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

// MARK: - Edit Item View

struct EditItemView: View {
    @State private var title: String
    @State private var text: String
    var onSave: (String, String) -> Void
    var onClose: () -> Void

    init(
        initialTitle: String = "",
        initialText: String,
        onSave: @escaping (String, String) -> Void,
        onClose: @escaping () -> Void
    ) {
        _title = State(initialValue: initialTitle)
        _text = State(initialValue: initialText)
        self.onSave = onSave
        self.onClose = onClose
    }

    init(
        initialText: String,
        onSave: @escaping (String) -> Void,
        onClose: @escaping () -> Void
    ) {
        _title = State(initialValue: "")
        _text = State(initialValue: initialText)
        self.onSave = { _, newText in onSave(newText) }
        self.onClose = onClose
    }

    private var lineCount: Int {
        text.isEmpty ? 0 : text.components(separatedBy: .newlines).count
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Title:")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField(String(localized: "Optional custom title"), text: $title)
                        .textFieldStyle(.roundedBorder)
                }

                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 190)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
            }
            .padding(16)

            Divider()

            HStack {
                HStack(spacing: 6) {
                    Text("\(text.count) \(text.count == 1 ? String(localized: "character") : String(localized: "characters"))")
                    Text("·")
                    Text("\(lineCount) \(lineCount == 1 ? String(localized: "line") : String(localized: "lines"))")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Spacer()

                Button("Cancel", action: onClose)
                    .keyboardShortcut(.escape, modifiers: [])

                Button("Save") {
                    onSave(title, text)
                    onClose()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

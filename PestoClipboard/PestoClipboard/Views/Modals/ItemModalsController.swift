import AppKit
import SwiftUI

// MARK: - Item Modals Controller

@MainActor
final class ItemModalsController {
    static let shared = ItemModalsController()

    private var renameWindow: NSWindow?
    private var renameDelegate: ModalWindowDelegate?

    private var newItemWindow: NSWindow?
    private var newItemDelegate: ModalWindowDelegate?

    private init() {}

    // MARK: - Rename Item Modal (⌘R)

    func showRenameWindow(for item: ClipboardItem, historyManager: ClipboardHistoryManager) {
        renameWindow?.close()
        renameWindow = nil
        renameDelegate = nil

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 160),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Rename Clipboard Item")
        window.isReleasedWhenClosed = false
        window.level = .floating

        let delegate = ModalWindowDelegate { [weak self] in
            self?.renameWindow = nil
            self?.renameDelegate = nil
        }
        window.delegate = delegate
        renameDelegate = delegate

        let view = RenameItemModalView(
            initialTitle: item.customTitle ?? "",
            fallbackName: item.cardKind.displayName,
            onSave: { newTitle in
                historyManager.renameItem(item, newTitle: newTitle)
            },
            onClose: { [weak self] in
                self?.renameWindow?.close()
            }
        )

        window.contentView = NSHostingView(rootView: view)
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

        renameWindow = window
    }

    // MARK: - New Text Item Modal (⌘N)

    func showNewTextItemWindow(
        historyManager: ClipboardHistoryManager,
        defaultPinboard: Pinboard? = nil
    ) {
        newItemWindow?.close()
        newItemWindow = nil
        newItemDelegate = nil

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 340),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "New Text Item")
        window.minSize = NSSize(width: 400, height: 280)
        window.isReleasedWhenClosed = false
        window.level = .floating

        let delegate = ModalWindowDelegate { [weak self] in
            self?.newItemWindow = nil
            self?.newItemDelegate = nil
        }
        window.delegate = delegate
        newItemDelegate = delegate

        let view = NewTextItemModalView(
            historyManager: historyManager,
            defaultPinboard: defaultPinboard,
            onCreate: { title, text, pinboard in
                historyManager.createManualTextItem(title: title, text: text, pinboard: pinboard)
            },
            onClose: { [weak self] in
                self?.newItemWindow?.close()
            }
        )

        window.contentView = NSHostingView(rootView: view)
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

        newItemWindow = window
    }
}

// MARK: - Modal Window Delegate

private final class ModalWindowDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

// MARK: - Rename Item Modal View

struct RenameItemModalView: View {
    @State private var title: String
    @FocusState private var isTitleFocused: Bool

    let fallbackName: String
    let onSave: (String?) -> Void
    let onClose: () -> Void

    private let hadInitialTitle: Bool

    init(
        initialTitle: String,
        fallbackName: String,
        onSave: @escaping (String?) -> Void,
        onClose: @escaping () -> Void
    ) {
        _title = State(initialValue: initialTitle)
        self.hadInitialTitle = !initialTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.fallbackName = fallbackName
        self.onSave = onSave
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Custom Title")
                    .font(.headline)

                TextField(
                    String(localized: "\(fallbackName) (leave empty to reset)"),
                    text: $title
                )
                .textFieldStyle(.roundedBorder)
                .focused($isTitleFocused)
                .onSubmit {
                    saveAndClose()
                }

                Text("Displayed in the card header and searchable from Power Search.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack {
                if hadInitialTitle || !title.isEmpty {
                    Button("Clear Title") {
                        onSave(nil)
                        onClose()
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Cancel", action: onClose)
                    .keyboardShortcut(.escape, modifiers: [])

                Button("Save") {
                    saveAndClose()
                }
                .keyboardShortcut(.return, modifiers: [])
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 380, height: 160)
        .onAppear {
            isTitleFocused = true
        }
    }

    private func saveAndClose() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(trimmed.isEmpty ? nil : trimmed)
        onClose()
    }
}

// MARK: - New Text Item Modal View

struct NewTextItemModalView: View {
    @ObservedObject var historyManager: ClipboardHistoryManager
    @State private var title: String = ""
    @State private var text: String = ""
    @State private var selectedPinboardID: UUID?
    @FocusState private var focusedField: Field?

    let onCreate: (String?, String, Pinboard?) -> Void
    let onClose: () -> Void

    private enum Field {
        case title
        case body
    }

    init(
        historyManager: ClipboardHistoryManager,
        defaultPinboard: Pinboard?,
        onCreate: @escaping (String?, String, Pinboard?) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.historyManager = historyManager
        _selectedPinboardID = State(initialValue: defaultPinboard?.id)
        self.onCreate = onCreate
        self.onClose = onClose
    }

    private var selectedPinboard: Pinboard? {
        guard let selectedPinboardID else { return nil }
        return historyManager.pinboards.first { $0.id == selectedPinboardID }
    }

    private var canCreate: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    TextField(String(localized: "Title (optional)"), text: $title)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .title)

                    Picker(String(localized: "Pinboard"), selection: $selectedPinboardID) {
                        Text("Clipboard Only").tag(nil as UUID?)
                        if !historyManager.pinboards.isEmpty {
                            Divider()
                            ForEach(historyManager.pinboards) { board in
                                HStack(spacing: 6) {
                                    Text(board.name)
                                }
                                .tag(board.id as UUID?)
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 165)
                }

                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .focused($focusedField, equals: .body)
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
                Text("\(text.count) \(text.count == 1 ? String(localized: "character") : String(localized: "characters"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Cancel", action: onClose)
                    .keyboardShortcut(.escape, modifiers: [])

                Button("Create") {
                    createAndClose()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!canCreate)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 400, minHeight: 280)
        .onAppear {
            focusedField = .body
        }
    }

    private func createAndClose() {
        guard canCreate else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        onCreate(trimmedTitle.isEmpty ? nil : trimmedTitle, text, selectedPinboard)
        onClose()
    }
}

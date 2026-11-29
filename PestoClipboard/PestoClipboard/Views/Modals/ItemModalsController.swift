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

    private var pinboardWindow: NSWindow?
    private var pinboardDelegate: ModalWindowDelegate?
    private var openProtectionUntil: TimeInterval = 0
    private var resignObserver: NSObjectProtocol?

    var activePinboardWindow: NSWindow? {
        pinboardWindow
    }

    private init() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleApplicationDidResignActive()
            }
        }
    }

    private func handleApplicationDidResignActive() {
        guard ProcessInfo.processInfo.systemUptime < openProtectionUntil else { return }
        let activeModal = [pinboardWindow, renameWindow, newItemWindow].compactMap { $0 }.first { $0.isVisible }
        guard let activeModal else { return }
        DispatchQueue.main.async {
            guard activeModal.isVisible else { return }
            NSApp.activate()
            activeModal.orderFrontRegardless()
            activeModal.makeKeyAndOrderFront(nil)
        }
    }

    private func presentModalWindow(_ window: NSWindow) {
        openProtectionUntil = ProcessInfo.processInfo.systemUptime + 0.55
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)

        RunLoop.main.perform(inModes: [.default]) { [weak window] in
            MainActor.assumeIsolated {
                guard let window, window.isVisible else { return }
                NSApp.activate()
                window.orderFrontRegardless()
                window.makeKeyAndOrderFront(nil)
                Self.focusFirstTextInput(in: window)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak window] in
            guard let window, window.isVisible else { return }
            NSApp.activate()
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
            Self.focusFirstTextInput(in: window)
        }
    }

    private static func focusFirstTextInput(in window: NSWindow) {
        if window.firstResponder is NSTextView {
            return
        }
        guard let root = window.contentView else { return }
        if let textField = firstEditableTextField(in: root) {
            window.makeFirstResponder(textField)
        }
    }

    private static func firstEditableTextField(in view: NSView) -> NSTextField? {
        if let tf = view as? NSTextField, tf.isEditable, tf.acceptsFirstResponder {
            return tf
        }
        for subview in view.subviews {
            if let found = firstEditableTextField(in: subview) {
                return found
            }
        }
        return nil
    }

    private func restoreDrawerFocusIfVisible() {
        DispatchQueue.main.async {
            let hasOtherModal = [self.pinboardWindow, self.renameWindow, self.newItemWindow]
                .compactMap { $0 }
                .contains { $0.isVisible }
            guard !hasOtherModal else { return }
            if let panel = NSApp.windows.compactMap({ $0 as? FloatingPanel }).first(where: \.isVisible) {
                panel.makeKeyAndOrderFront(nil)
            }
        }
    }

    // MARK: - Create & Edit Pinboard Modals

    func showCreatePinboardWindow(
        historyManager: ClipboardHistoryManager,
        initialItem: ClipboardItem? = nil,
        onCreated: ((Pinboard) -> Void)? = nil
    ) {
        pinboardWindow?.close()
        pinboardWindow = nil
        pinboardDelegate = nil

        let summary: String? = initialItem.map { item in
            let text = item.effectiveHeaderTitle
            let detail = item.displayText
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? text : String(detail.prefix(36))
        }

        let height: CGFloat = (summary != nil) ? 236 : 216
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "New Pinboard")
        window.isReleasedWhenClosed = false
        window.level = .floating

        let delegate = ModalWindowDelegate { [weak self] in
            self?.openProtectionUntil = 0
            self?.pinboardWindow = nil
            self?.pinboardDelegate = nil
            self?.restoreDrawerFocusIfVisible()
        }
        window.delegate = delegate
        pinboardDelegate = delegate

        let view = CreatePinboardPopover(
            initialItemSummary: summary,
            onCreate: { [weak self] name, color in
                let created = historyManager.createPinboard(name: name, colorHex: color.rawValue)
                if let initialItem, !initialItem.isDeleted {
                    historyManager.addItem(initialItem, to: created)
                }
                onCreated?(created)
                self?.pinboardWindow?.close()
            },
            onCancel: { [weak self] in
                self?.pinboardWindow?.close()
            }
        )

        window.contentView = NSHostingView(rootView: view)
        pinboardWindow = window
        presentModalWindow(window)
    }

    func showEditPinboardWindow(
        for pinboard: Pinboard,
        historyManager: ClipboardHistoryManager
    ) {
        pinboardWindow?.close()
        pinboardWindow = nil
        pinboardDelegate = nil

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 216),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Edit Pinboard")
        window.isReleasedWhenClosed = false
        window.level = .floating

        let delegate = ModalWindowDelegate { [weak self] in
            self?.openProtectionUntil = 0
            self?.pinboardWindow = nil
            self?.pinboardDelegate = nil
            self?.restoreDrawerFocusIfVisible()
        }
        window.delegate = delegate
        pinboardDelegate = delegate

        let view = RenamePinboardPopover(
            pinboard: pinboard,
            onSave: { [weak self] newName, newColor in
                historyManager.renamePinboard(pinboard, newName: newName)
                historyManager.updatePinboardColor(pinboard, colorHex: newColor.rawValue)
                self?.pinboardWindow?.close()
            },
            onCancel: { [weak self] in
                self?.pinboardWindow?.close()
            }
        )

        window.contentView = NSHostingView(rootView: view)
        pinboardWindow = window
        presentModalWindow(window)
    }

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
            self?.openProtectionUntil = 0
            self?.renameWindow = nil
            self?.renameDelegate = nil
            self?.restoreDrawerFocusIfVisible()
        }
        window.delegate = delegate
        renameDelegate = delegate

        let view = RenameItemModalView(
            initialTitle: item.customTitle ?? "",
            fallbackName: item.primaryPinboard?.name ?? item.cardKind.displayName,
            onSave: { newTitle in
                historyManager.renameItem(item, newTitle: newTitle)
            },
            onClose: { [weak self] in
                self?.renameWindow?.close()
            }
        )

        window.contentView = NSHostingView(rootView: view)
        renameWindow = window
        presentModalWindow(window)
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
            self?.openProtectionUntil = 0
            self?.newItemWindow = nil
            self?.newItemDelegate = nil
            self?.restoreDrawerFocusIfVisible()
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
        newItemWindow = window
        presentModalWindow(window)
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

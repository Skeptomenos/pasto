import AppKit
import Combine
import SwiftUI

// MARK: - Quick Look Live Session State

@MainActor
final class QuickLookSessionState: ObservableObject {
    @Published var item: ClipboardItem?
    @Published var targetAppName: String?

    var historyManager: ClipboardHistoryManager
    var onPaste: (ClipboardItem, Bool) -> Void
    var onClose: () -> Void

    init(
        historyManager: ClipboardHistoryManager? = nil,
        onPaste: @escaping (ClipboardItem, Bool) -> Void = { _, _ in },
        onClose: @escaping () -> Void = {}
    ) {
        self.historyManager = historyManager ?? .shared
        self.onPaste = onPaste
        self.onClose = onClose
    }
}

// MARK: - Quick Look Container View

private struct QuickLookPreviewContainerView: View {
    @ObservedObject var state: QuickLookSessionState

    var body: some View {
        Group {
            if let item = state.item, !item.isDeleted {
                QuickLookPreviewView(
                    item: item,
                    historyManager: state.historyManager,
                    targetAppName: state.targetAppName,
                    onPaste: state.onPaste,
                    onClose: state.onClose
                )
                .id(item.id)
                .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .animation(.easeInOut(duration: 0.12), value: state.item?.id)
        .frame(minWidth: 420, minHeight: 300)
        .padding(8)
    }
}

// MARK: - Quick Look Panel

private final class QuickLookPanel: NSPanel {
    var onDismissKey: (() -> Void)?
    var onNavigateDelta: ((Int) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case Constants.spaceKeyCode, 53: // Space or Escape
            onDismissKey?()
        case 123: // Left arrow
            onNavigateDelta?(-1)
        case 124: // Right arrow
            onNavigateDelta?(1)
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onDismissKey?()
    }
}

// MARK: - Quick Look Window Controller

@MainActor
final class QuickLookWindowController {
    static let shared = QuickLookWindowController()

    private static let defaultSize = NSSize(width: 560, height: 390)
    private static let minSize = NSSize(width: 440, height: 300)
    private static let maxSize = NSSize(width: 960, height: 760)
    private static let drawerGap: CGFloat = 16

    private var panel: QuickLookPanel?
    private let sessionState = QuickLookSessionState()
    private weak var boundViewModel: HistoryViewModel?
    private var viewModelCancellables = Set<AnyCancellable>()
    private var settingsCancellables = Set<AnyCancellable>()
    private var localKeyMonitor: Any?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var previewWindow: NSPanel? {
        panel
    }

    var currentItemID: UUID? {
        sessionState.item?.id
    }

    private init() {
        SettingsManager.shared.$showDuringScreenSharing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] allowSharing in
                self?.panel?.sharingType = allowSharing ? .readOnly : .none
            }
            .store(in: &settingsCancellables)
    }

    // MARK: - Live ViewModel Binding

    /// Binds Quick Look to `viewModel.itemToPreview` so pressing Space, Escape, or Left/Right arrows
    /// automatically shows, updates, or dismisses the floating preview card in sync with selection.
    func bind(
        to viewModel: HistoryViewModel,
        onPaste: @escaping (ClipboardItem, Bool) -> Void
    ) {
        viewModelCancellables.removeAll()
        boundViewModel = viewModel
        sessionState.historyManager = viewModel.historyManager
        sessionState.targetAppName = viewModel.targetApplicationName
        sessionState.onPaste = { [weak self] item, asPlainText in
            self?.close()
            onPaste(item, asPlainText)
        }
        sessionState.onClose = { [weak self, weak viewModel] in
            viewModel?.itemToPreview = nil
            self?.hidePanel()
        }

        viewModel.$targetApplicationName
            .receive(on: DispatchQueue.main)
            .sink { [weak self] appName in
                self?.sessionState.targetAppName = appName
            }
            .store(in: &viewModelCancellables)

        viewModel.$itemToPreview
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak viewModel] item in
                guard let self else { return }
                if let item, !item.isDeleted {
                    self.sessionState.targetAppName = viewModel?.targetApplicationName
                    self.present(item: item)
                } else {
                    self.hidePanel()
                }
            }
            .store(in: &viewModelCancellables)
    }

    // MARK: - Imperative Presentation

    func show(
        item: ClipboardItem,
        viewModel: HistoryViewModel,
        onPaste: @escaping (ClipboardItem, Bool) -> Void
    ) {
        if boundViewModel !== viewModel {
            bind(to: viewModel, onPaste: onPaste)
        }
        viewModel.itemToPreview = item
        present(item: item)
    }

    func show(
        item: ClipboardItem,
        historyManager: ClipboardHistoryManager,
        targetAppName: String? = nil,
        onPaste: ((ClipboardItem, Bool) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        sessionState.historyManager = historyManager
        sessionState.targetAppName = targetAppName
        sessionState.onPaste = { [weak self] pasteItem, asPlainText in
            self?.close()
            if let onPaste {
                onPaste(pasteItem, asPlainText)
            } else {
                PasteHelper.writeToClipboard(item: pasteItem, pasteboard: .general, asPlainText: asPlainText)
            }
        }
        sessionState.onClose = { [weak self] in
            self?.hidePanel()
            onClose?()
        }
        present(item: item)
    }

    func update(item: ClipboardItem) {
        guard !item.isDeleted else {
            close()
            return
        }
        sessionState.item = item
    }

    func close() {
        boundViewModel?.itemToPreview = nil
        hidePanel()
    }

    func hide() {
        close()
    }

    // MARK: - Internal Panel Lifecycle

    private func present(item: ClipboardItem) {
        let wasVisible = isVisible
        sessionState.item = item

        let panel = ensurePanel()
        panel.sharingType = SettingsManager.shared.showDuringScreenSharing ? .readOnly : .none

        if !wasVisible {
            positionAboveDrawer(panel)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
            installKeyMonitor()
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func hidePanel() {
        removeKeyMonitor()
        sessionState.item = nil
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func ensurePanel() -> QuickLookPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = QuickLookPanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isMovableByWindowBackground = true
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false // SwiftUI renders the continuous 18pt card shadow cleanly
        newPanel.minSize = Self.minSize
        newPanel.maxSize = Self.maxSize
        newPanel.isReleasedWhenClosed = false
        newPanel.sharingType = SettingsManager.shared.showDuringScreenSharing ? .readOnly : .none

        newPanel.onDismissKey = { [weak self] in
            self?.close()
        }
        newPanel.onNavigateDelta = { [weak self] delta in
            self?.boundViewModel?.moveSelection(by: delta)
        }

        let hosting = NSHostingView(rootView: QuickLookPreviewContainerView(state: sessionState))
        hosting.frame = NSRect(origin: .zero, size: Self.defaultSize)
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting

        self.panel = newPanel
        return newPanel
    }

    private func positionAboveDrawer(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main else {
            panel.center()
            return
        }

        let visible = screen.visibleFrame
        let size = panel.frame.size
        let drawerHeight = CGFloat(SettingsManager.shared.drawerHeight)

        let targetX = visible.midX - size.width / 2
        let desiredY = visible.minY + Constants.drawerBottomInset + drawerHeight + Self.drawerGap

        let clampedX = max(visible.minX + 16, min(targetX, visible.maxX - size.width - 16))
        let clampedY = max(visible.minY + 16, min(desiredY, visible.maxY - size.height - 16))

        panel.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
    }

    // MARK: - Keyboard Monitor (Space / Escape while drawer or Quick Look has focus)

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }

            // Don't intercept typing inside text fields (e.g., Rename/Edit modals or active search field)
            if let firstResponder = NSApp.keyWindow?.firstResponder,
               firstResponder is NSTextView,
               NSApp.keyWindow !== self.panel {
                return event
            }

            if event.keyCode == 53 { // Escape
                self.close()
                return nil
            }

            if event.keyCode == Constants.spaceKeyCode && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                self.close()
                return nil
            }

            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

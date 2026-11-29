import AppKit
import Combine
import SwiftUI

struct HistoryView: View {
    enum FocusField {
        case list
        case search
    }

    @StateObject private var viewModel: HistoryViewModel
    @ObservedObject private var settings = SettingsManager.shared
    @FocusState private var focusedField: FocusField?
    @Environment(\.colorScheme) private var colorScheme

    let onDismiss: () -> Void
    let onSettings: () -> Void
    var onResizeHeight: ((CGFloat) -> Void)?
    var previousAppNameProvider: (() -> String?)?

    init(
        historyManager: ClipboardHistoryManager,
        clipboardMonitor: ClipboardMonitor,
        onDismiss: @escaping () -> Void,
        onSettings: @escaping () -> Void,
        onResizeHeight: ((CGFloat) -> Void)? = nil,
        previousAppNameProvider: (() -> String?)? = nil,
        targetAppProvider: (() -> NSRunningApplication?)? = nil,
        onPrepareForPaste: (() -> NSRunningApplication?)? = nil
    ) {
        let vm = HistoryViewModel(
            historyManager: historyManager,
            clipboardMonitor: clipboardMonitor
        )
        vm.targetAppProvider = targetAppProvider
        vm.onPrepareForPaste = onPrepareForPaste
        _viewModel = StateObject(wrappedValue: vm)
        self.onDismiss = onDismiss
        self.onSettings = onSettings
        self.onResizeHeight = onResizeHeight
        self.previousAppNameProvider = previousAppNameProvider
    }

    private var isSearchFocused: Bool {
        viewModel.isSearchActive || focusedField == .search
    }

    private var isEffectiveCompactMode: Bool {
        settings.compactMode || settings.drawerHeight < Double(Constants.compactModeHeightThreshold)
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBarView(
                viewModel: viewModel,
                onSettings: onSettings,
                onResizeHeight: onResizeHeight,
                onSubmitSearch: {
                    viewModel.activateSelectedItem(
                        asPlainText: settings.plainTextMode,
                        onDismiss: onDismiss
                    )
                }
            )

            CardCarouselView(
                viewModel: viewModel,
                isCompact: isEffectiveCompactMode,
                onDismiss: onDismiss
            )
        }
        .frame(minWidth: 320, minHeight: Constants.minDrawerHeight)
        .background(drawerBackground)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(drawerBorderGradient, lineWidth: 1)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focusedField, equals: .list)
        .onAppear {
            bindQuickLook()
            if focusedField == nil {
                focusedField = .list
            }
        }
        .onReceive(AppEventBus.shared.publisher(for: .showHistoryPanel)) {
            if !viewModel.isSearchActive {
                focusedField = .list
            }
            viewModel.onPanelShow(previousAppName: previousAppNameProvider?())
        }
        .onReceive(AppEventBus.shared.publisher(for: .hideHistoryPanel)) {
            QuickLookWindowController.shared.close()
        }
        .onReceive(AppEventBus.shared.publisher(for: .deleteSelectedItem)) {
            guard !isSearchFocused else { return }
            viewModel.deleteSelectedItem()
        }
        .onReceive(AppEventBus.shared.publisher(for: .cycleNextPinboard)) {
            viewModel.selectNextPinboard()
        }
        .onReceive(AppEventBus.shared.publisher(for: .cyclePreviousPinboard)) {
            viewModel.selectPreviousPinboard()
        }
        .onReceive(AppEventBus.shared.publisher(for: .toggleQuickLook)) {
            viewModel.toggleQuickLookForSelected()
        }
        .onReceive(AppEventBus.shared.publisher(for: .focusSearch)) {
            viewModel.activateSearch()
            focusedField = .search
        }
        .onReceive(AppEventBus.shared.publisher(for: .openNewTextItem)) {
            viewModel.isCreatingNewItem = true
        }
        .onReceive(AppEventBus.shared.publisher(for: .renameSelectedItem)) {
            viewModel.triggerRenameForSelected()
        }
        .onReceive(AppEventBus.shared.publisher(for: .editSelectedItem)) {
            viewModel.triggerEditForSelected()
        }
        .historyKeyboardHandlers(
            viewModel: viewModel,
            focusedField: $focusedField,
            isSearchFocused: isSearchFocused,
            onDismiss: onDismiss,
            onSettings: onSettings
        )
        .onChange(of: viewModel.isSearchActive) { _, active in
            if !active {
                focusedField = .list
            }
        }
        .onChange(of: viewModel.itemToEdit) { _, newItem in
            if let item = newItem {
                EditWindowController.shared.showEditWindow(
                    for: item,
                    historyManager: viewModel.historyManager
                )
                viewModel.itemToEdit = nil
            }
        }
        .onChange(of: viewModel.itemToRename) { _, newItem in
            if let item = newItem {
                ItemModalsController.shared.showRenameWindow(
                    for: item,
                    historyManager: viewModel.historyManager
                )
                viewModel.itemToRename = nil
            }
        }
        .onChange(of: viewModel.isCreatingNewItem) { _, creating in
            if creating {
                ItemModalsController.shared.showNewTextItemWindow(
                    historyManager: viewModel.historyManager,
                    defaultPinboard: viewModel.selectedPinboard
                )
                viewModel.isCreatingNewItem = false
            }
        }
        .onChange(of: viewModel.isCreatingPinboard) { _, creating in
            if creating {
                let itemToPin = viewModel.pendingItemForNewPinboard
                viewModel.pendingItemForNewPinboard = nil
                viewModel.isCreatingPinboard = false
                ItemModalsController.shared.showCreatePinboardWindow(
                    historyManager: viewModel.historyManager,
                    initialItem: itemToPin,
                    onCreated: { created in
                        if itemToPin == nil || viewModel.selectedPinboard != nil {
                            viewModel.selectPinboard(created)
                        }
                    }
                )
            }
        }
        .onChange(of: viewModel.pinboardToEdit) { _, target in
            if let board = target {
                viewModel.pinboardToEdit = nil
                ItemModalsController.shared.showEditPinboardWindow(
                    for: board,
                    historyManager: viewModel.historyManager
                )
            }
        }
        .alert(
            "Error",
            isPresented: errorAlertBinding,
            presenting: viewModel.historyManager.lastError
        ) { _ in
            Button("OK") { viewModel.clearError() }
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private func bindQuickLook() {
        QuickLookWindowController.shared.bind(to: viewModel) { item, asPlainText in
            viewModel.pasteItem(item, asPlainText: asPlainText, onDismiss: onDismiss)
        }
    }

    @ViewBuilder
    private var drawerBackground: some View {
        if settings.useTransparentBackground {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                (colorScheme == .dark
                    ? Color(red: 0.09, green: 0.095, blue: 0.115).opacity(0.55)
                    : Color(red: 0.96, green: 0.955, blue: 0.945).opacity(0.62))
            }
        } else {
            colorScheme == .dark
                ? Color(red: 0.11, green: 0.115, blue: 0.13)
                : Color(nsColor: .windowBackgroundColor)
        }
    }

    private var drawerBorderGradient: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(0.22), Color.white.opacity(0.08)]
                : [Color.white.opacity(0.85), Color.black.opacity(0.10)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { viewModel.hasError },
            set: { if !$0 { viewModel.clearError() } }
        )
    }
}

// MARK: - Preview

#Preview {
    let historyManager = ClipboardHistoryManager(persistenceController: PersistenceController(inMemory: true))
    let clipboardMonitor = ClipboardMonitor(historyManager: historyManager)
    return HistoryView(
        historyManager: historyManager,
        clipboardMonitor: clipboardMonitor,
        onDismiss: {},
        onSettings: {}
    )
    .frame(width: 1100, height: 306)
}

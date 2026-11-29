import AppKit
import SwiftUI

/// Compact vertical popover mounted directly under the macOS menu bar icon
/// when "Compact menu bar popover" is enabled in Settings → General.
struct MenuBarPopoverView: View {
    private enum PopoverFocus: Hashable {
        case search
    }

    @StateObject private var viewModel: HistoryViewModel
    @ObservedObject private var settings = SettingsManager.shared
    @FocusState private var focusedField: PopoverFocus?
    @State private var hasAccessibilityPermission = AccessibilityHelper.hasPermission

    let onDismiss: () -> Void
    let onOpenDrawer: () -> Void
    let onSettings: () -> Void
    var targetAppProvider: (() -> NSRunningApplication?)?

    init(
        historyManager: ClipboardHistoryManager,
        clipboardMonitor: ClipboardMonitor,
        onDismiss: @escaping () -> Void,
        onOpenDrawer: @escaping () -> Void,
        onSettings: @escaping () -> Void,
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
        self.onOpenDrawer = onOpenDrawer
        self.onSettings = onSettings
        self.targetAppProvider = targetAppProvider
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchBar(
                    text: $viewModel.searchText,
                    focusBinding: $focusedField,
                    focusValue: .search
                )

                Button {
                    onDismiss()
                    onOpenDrawer()
                } label: {
                    Image(systemName: "rectangle.bottomhalf.inset.filled")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Expand Bottom Paste Drawer"))
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

            Divider()

            // Pinboard category strip (3A)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    Button {
                        viewModel.selectClipboardTab()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 10.5, weight: viewModel.selectedPinboard == nil ? .semibold : .regular))
                            Text("Clipboard")
                                .font(.system(size: 11.5, weight: viewModel.selectedPinboard == nil ? .semibold : .regular))
                        }
                        .foregroundStyle(viewModel.selectedPinboard == nil ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(viewModel.selectedPinboard == nil ? Color.primary.opacity(0.11) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)

                    ForEach(viewModel.pinboards) { board in
                        let isSelected = viewModel.selectedPinboard == board
                        Button {
                            viewModel.togglePinboardFilter(board)
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(board.swiftUIColor)
                                    .frame(width: 8, height: 8)
                                Text(board.name)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(isSelected ? board.swiftUIColor.opacity(0.16) : Color.clear)
                            )
                            .overlay {
                                if isSelected {
                                    Capsule().strokeBorder(board.swiftUIColor.opacity(0.55), lineWidth: 1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        viewModel.presentCreatePinboard()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "New Pinboard"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }

            Divider()

            if !hasAccessibilityPermission && settings.pasteAutomatically {
                Button {
                    onDismiss()
                    AccessibilityPermissionGuideController.shared.showGuide()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Enable Accessibility for Direct Paste")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.forward.square")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.orange.opacity(0.12))
                }
                .buttonStyle(.plain)

                Divider()
            }

            if viewModel.filteredDecorators.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text(viewModel.hasActiveFilters ? "No matching items" : "Clipboard is empty")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HistoryListView(
                    viewModel: viewModel,
                    isSearchFocused: focusedField == .search,
                    onDismiss: onDismiss
                )
            }

            Divider()

            ToolbarView(
                plainTextMode: $settings.plainTextMode,
                showStarredOnly: $viewModel.showStarredOnly,
                isPaused: Binding(
                    get: { viewModel.clipboardMonitor.isPaused },
                    set: { viewModel.clipboardMonitor.isPaused = $0 }
                ),
                onDelete: {
                    viewModel.deleteSelectedItem()
                },
                onSettings: {
                    onDismiss()
                    onSettings()
                }
            )
        }
        .frame(width: 340, height: 440)
        .onAppear {
            hasAccessibilityPermission = AccessibilityHelper.hasPermission
            viewModel.onPanelShow(previousAppName: targetAppProvider?()?.localizedName)
        }
        .onChange(of: viewModel.isCreatingPinboard) { _, creating in
            if creating {
                let itemToPin = viewModel.pendingItemForNewPinboard
                viewModel.pendingItemForNewPinboard = nil
                viewModel.isCreatingPinboard = false
                onDismiss()
                ItemModalsController.shared.showCreatePinboardWindow(
                    historyManager: viewModel.historyManager,
                    initialItem: itemToPin
                )
            }
        }
        .onChange(of: viewModel.itemToRename) { _, item in
            if let item {
                viewModel.itemToRename = nil
                onDismiss()
                ItemModalsController.shared.showRenameWindow(
                    for: item,
                    historyManager: viewModel.historyManager
                )
            }
        }
        .onChange(of: viewModel.itemToEdit) { _, item in
            if let item {
                viewModel.itemToEdit = nil
                onDismiss()
                EditWindowController.shared.showEditWindow(
                    for: item,
                    historyManager: viewModel.historyManager
                )
            }
        }
        .onKeyPress(.upArrow) {
            viewModel.moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            viewModel.moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(keys: [.return]) { press in
            let plain = press.modifiers.contains(.shift) || settings.plainTextMode
            viewModel.activateSelectedItem(asPlainText: plain, onDismiss: onDismiss)
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }
}

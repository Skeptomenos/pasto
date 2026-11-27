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

    let onDismiss: () -> Void
    let onOpenDrawer: () -> Void
    let onSettings: () -> Void

    init(
        historyManager: ClipboardHistoryManager,
        clipboardMonitor: ClipboardMonitor,
        onDismiss: @escaping () -> Void,
        onOpenDrawer: @escaping () -> Void,
        onSettings: @escaping () -> Void
    ) {
        _viewModel = StateObject(wrappedValue: HistoryViewModel(
            historyManager: historyManager,
            clipboardMonitor: clipboardMonitor
        ))
        self.onDismiss = onDismiss
        self.onOpenDrawer = onOpenDrawer
        self.onSettings = onSettings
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
    }
}

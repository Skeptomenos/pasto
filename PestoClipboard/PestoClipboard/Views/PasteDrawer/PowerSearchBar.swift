import AppKit
import SwiftUI

// MARK: - Power Search Bar (Paste Active Search Pill)

struct PowerSearchBar: View {
    @ObservedObject var viewModel: HistoryViewModel
    var onEscape: (() -> Void)? = nil
    var onSubmit: (() -> Void)? = nil

    @FocusState private var isSearchFieldFocused: Bool

    private static let focusStrokeColor = Color(hex: "#0A84FF") ?? .accentColor

    private var hasSmartFilterChips: Bool {
        viewModel.showStarredOnly
            || viewModel.selectedKindFilter != nil
            || viewModel.selectedAppFilter != nil
            || viewModel.selectedDateFilter != nil
    }

    private var selectedAppOption: SourceAppFilterOption? {
        Self.resolveSelectedAppOption(
            selectedAppKey: viewModel.selectedAppFilter,
            availableApps: viewModel.availableSourceApps
        )
    }

    static func resolveSelectedAppOption(
        selectedAppKey: String?,
        availableApps: [SourceAppFilterOption]
    ) -> SourceAppFilterOption? {
        guard let key = selectedAppKey, !key.isEmpty else { return nil }
        return availableApps.first { $0.id == key || $0.bundleID == key || $0.name == key }
            ?? SourceAppFilterOption(id: key, name: key, bundleID: nil, bundlePath: nil)
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            // Active smart filter chips
            if viewModel.showStarredOnly {
                SearchFilterChip(
                    title: String(localized: "Pinned"),
                    systemImage: "pin.fill"
                ) {
                    viewModel.showStarredOnly = false
                }
            }

            if let kind = viewModel.selectedKindFilter {
                SearchFilterChip(
                    title: kind.displayName,
                    systemImage: kind.systemImage
                ) {
                    viewModel.selectedKindFilter = nil
                }
            }

            if let appOption = selectedAppOption {
                SearchFilterChip(
                    title: appOption.name,
                    nsImage: appOption.icon,
                    systemImage: "app.dashed"
                ) {
                    viewModel.selectedAppFilter = nil
                }
            }

            if let dateFilter = viewModel.selectedDateFilter {
                SearchFilterChip(
                    title: dateFilter.displayName,
                    systemImage: dateFilter.systemImage
                ) {
                    viewModel.selectedDateFilter = nil
                }
            }

            // Live search query field
            TextField("Search Clipboard...", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isSearchFieldFocused)
                .onSubmit {
                    onSubmit?()
                }
                .onExitCommand {
                    viewModel.deactivateSearchAndClear()
                    onEscape?()
                }

            // Clear & close search button
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    viewModel.deactivateSearchAndClear()
                }
                onEscape?()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Clear and Close Search"))

            // Smart filter menu button
            filterMenuButton
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .frame(maxWidth: 500)
        .background {
            Capsule()
                .fill(Color.primary.opacity(0.06))
        }
        .overlay {
            Capsule()
                .strokeBorder(Self.focusStrokeColor, lineWidth: 2)
        }
        .onAppear {
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .onReceive(AppEventBus.shared.publisher(for: .focusSearch)) {
            isSearchFieldFocused = true
        }
    }

    // MARK: - Filter Menu

    private var filterMenuButton: some View {
        Menu {
            Button {
                viewModel.showStarredOnly.toggle()
            } label: {
                HStack {
                    Label("Pinned Only", systemImage: "pin.fill")
                    if viewModel.showStarredOnly {
                        Spacer()
                        Image(systemName: "checkmark")
                    }
                }
            }

            Divider()

            Menu {
                ForEach(PasteCardKind.allCases) { kind in
                    Button {
                        if viewModel.selectedKindFilter == kind {
                            viewModel.selectedKindFilter = nil
                        } else {
                            viewModel.selectedKindFilter = kind
                        }
                    } label: {
                        HStack {
                            Label(kind.displayName, systemImage: kind.systemImage)
                            if viewModel.selectedKindFilter == kind {
                                Spacer()
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label("Content Type", systemImage: "square.grid.2x2")
            }

            if !viewModel.availableSourceApps.isEmpty {
                Menu {
                    ForEach(viewModel.availableSourceApps) { app in
                        Button {
                            if viewModel.selectedAppFilter == app.id {
                                viewModel.selectedAppFilter = nil
                            } else {
                                viewModel.selectedAppFilter = app.id
                            }
                        } label: {
                            HStack {
                                Text(app.name)
                                if viewModel.selectedAppFilter == app.id {
                                    Spacer()
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("Source App", systemImage: "app.badge")
                }
            }

            Menu {
                ForEach(HistoryDateFilter.allCases) { dateFilter in
                    Button {
                        if viewModel.selectedDateFilter == dateFilter {
                            viewModel.selectedDateFilter = nil
                        } else {
                            viewModel.selectedDateFilter = dateFilter
                        }
                    } label: {
                        HStack {
                            Label(dateFilter.displayName, systemImage: dateFilter.systemImage)
                            if viewModel.selectedDateFilter == dateFilter {
                                Spacer()
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label("Date", systemImage: "calendar")
            }

            if hasSmartFilterChips || !viewModel.searchText.isEmpty {
                Divider()
                Button("Clear All Filters") {
                    viewModel.clearAllFilters()
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hasSmartFilterChips ? Self.focusStrokeColor : .secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Filter Results"))
    }
}

// MARK: - Removable Smart Filter Chip

private struct SearchFilterChip: View {
    let title: String
    var nsImage: NSImage? = nil
    let systemImage: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if let nsImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 13, height: 13)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Remove \(title) filter"))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background {
            Capsule()
                .fill(Color.primary.opacity(0.11))
        }
        .fixedSize()
    }
}

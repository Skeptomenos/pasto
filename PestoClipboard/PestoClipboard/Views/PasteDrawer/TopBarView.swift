import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Top Navigation Bar (Paste Pinboards Bar + Power Search)

struct TopBarView: View {
    @ObservedObject var viewModel: HistoryViewModel
    var onSettings: () -> Void
    var onResizeHeight: ((CGFloat) -> Void)? = nil
    var onClearHistory: (() -> Void)? = nil
    var onSubmitSearch: (() -> Void)? = nil

    @ObservedObject private var settings = SettingsManager.shared
    @ObservedObject private var pasteStack = PasteStackManager.shared
    @ObservedObject private var updater = UpdateManager.shared

    @State private var isHoveringResizeHandle = false
    @State private var isDraggingResize = false
    @State private var dragStartMouseY: CGFloat = 0
    @State private var dragStartHeight: CGFloat = Constants.defaultDrawerHeight
    @State private var showClearHistoryConfirmation = false
    @State private var hasAccessibilityPermission = AccessibilityHelper.hasPermission
    private let permissionPollTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    // MARK: - Pure Helpers (Testable)

    static func clampedDrawerHeight(startHeight: CGFloat, verticalDelta: CGFloat) -> CGFloat {
        (startHeight + verticalDelta).clamped(to: Constants.minDrawerHeight...Constants.maxDrawerHeight)
    }

    @discardableResult
    static func handleDrop(
        text: String,
        onto pinboard: Pinboard,
        in historyManager: ClipboardHistoryManager
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if let uuid = UUID(uuidString: trimmed),
           let existing = historyManager.items.first(where: { $0.id == uuid }) {
            historyManager.addItem(existing, to: pinboard)
            return true
        }

        if let item = historyManager.addTextItem(text, rtfData: nil, sourceApp: nil) {
            historyManager.addItem(item, to: pinboard)
            return true
        }

        return false
    }

    @discardableResult
    static func handleFileDrop(
        urls: [URL],
        onto pinboard: Pinboard,
        in historyManager: ClipboardHistoryManager
    ) -> Bool {
        let existingURLs = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existingURLs.isEmpty else { return false }
        let item = historyManager.addFileItem(urls: existingURLs, sourceApp: nil)
        historyManager.addItem(item, to: pinboard)
        return true
    }

    @discardableResult
    static func handleImageDrop(
        imageData: Data,
        onto pinboard: Pinboard,
        in historyManager: ClipboardHistoryManager
    ) -> Bool {
        guard !imageData.isEmpty, NSImage(data: imageData) != nil else { return false }
        let thumb = ThumbnailGenerator.generateThumbnail(from: imageData, maxSize: Constants.cardThumbnailMaxSize)
        let item = historyManager.addImageItem(imageData: imageData, thumbnailData: thumb, sourceApp: nil)
        historyManager.addItem(item, to: pinboard)
        return true
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            topResizeHandle

            ZStack {
                if viewModel.isSearchActive {
                    searchActiveBar
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    normalModeBar
                        .transition(.opacity)
                }
            }
            .frame(height: 40)
            .padding(.horizontal, 16)
            .animation(.easeInOut(duration: 0.16), value: viewModel.isSearchActive)
        }
        .alert(
            String(localized: "Clear Clipboard History?"),
            isPresented: $showClearHistoryConfirmation
        ) {
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Clear Unpinned"), role: .destructive) {
                viewModel.historyManager.clearAll()
            }
            Button(String(localized: "Clear All"), role: .destructive) {
                viewModel.historyManager.clearAllIncludingStarred()
            }
        } message: {
            Text("Choose whether to keep your pinned items or remove everything from clipboard history.")
        }
        .onAppear {
            hasAccessibilityPermission = AccessibilityHelper.hasPermission
        }
        .onReceive(permissionPollTimer) { _ in
            let current = AccessibilityHelper.hasPermission
            if current != hasAccessibilityPermission {
                hasAccessibilityPermission = current
            }
        }
        .onReceive(AppEventBus.shared.publisher(for: .showHistoryPanel)) {
            hasAccessibilityPermission = AccessibilityHelper.hasPermission
        }
    }

    // MARK: - Top 6pt Resize Drag Handle

    private var topResizeHandle: some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(Color.primary.opacity(isHoveringResizeHandle || isDraggingResize ? 0.28 : 0.08))
                .frame(width: 38, height: 3)
                .animation(.easeInOut(duration: 0.12), value: isHoveringResizeHandle)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 6)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !isHoveringResizeHandle {
                isHoveringResizeHandle = true
                NSCursor.resizeUpDown.push()
            } else if !hovering && isHoveringResizeHandle {
                isHoveringResizeHandle = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if isHoveringResizeHandle {
                isHoveringResizeHandle = false
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { _ in
                    let currentMouseY = NSEvent.mouseLocation.y
                    if !isDraggingResize {
                        isDraggingResize = true
                        dragStartMouseY = currentMouseY
                        dragStartHeight = CGFloat(settings.drawerHeight)
                    }
                    let deltaY = currentMouseY - dragStartMouseY
                    let newHeight = Self.clampedDrawerHeight(
                        startHeight: dragStartHeight,
                        verticalDelta: deltaY
                    )
                    settings.drawerHeight = Double(newHeight)
                    onResizeHeight?(newHeight)
                }
                .onEnded { _ in
                    isDraggingResize = false
                }
        )
    }

    // MARK: - Normal Mode Bar

    private var normalModeBar: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 8)

            HStack(spacing: 6) {
                // Search trigger button
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        viewModel.activateSearch()
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Search Clipboard (⌘F)"))

                // Clipboard history tab pill
                ClipboardTabPill(
                    isSelected: viewModel.selectedPinboard == nil,
                    action: { viewModel.selectClipboardTab() }
                )

                // Horizontal scrollable Pinboard tabs
                if !viewModel.pinboards.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Array(viewModel.pinboards.enumerated()), id: \.element.id) { index, board in
                                PinboardTabPill(
                                    pinboard: board,
                                    index: index,
                                    totalCount: viewModel.pinboards.count,
                                    isSelected: viewModel.selectedPinboard == board,
                                    viewModel: viewModel
                                )
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 720)
                }

                // Add Pinboard (+) button
                Button {
                    viewModel.isCreatingPinboard = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "New Pinboard"))
                .popover(isPresented: $viewModel.isCreatingPinboard, arrowEdge: .bottom) {
                    CreatePinboardPopover(
                        onCreate: { name, color in
                            let created = viewModel.historyManager.createPinboard(
                                name: name,
                                colorHex: color.rawValue
                            )
                            viewModel.isCreatingPinboard = false
                            viewModel.selectPinboard(created)
                        },
                        onCancel: {
                            viewModel.isCreatingPinboard = false
                        }
                    )
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            rightControlsCluster
        }
    }

    // MARK: - Search Active Mode Bar

    private var searchActiveBar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 8)

            HStack(spacing: 10) {
                PowerSearchBar(viewModel: viewModel, onSubmit: onSubmitSearch)

                // Compact tab strip (clock icon + colored 10pt pinboard dots) matching card-2-media.png
                compactTabStrip
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            rightControlsCluster
        }
    }

    private var compactTabStrip: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.selectClipboardTab()
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13.5, weight: viewModel.selectedPinboard == nil ? .semibold : .regular))
                    .foregroundStyle(viewModel.selectedPinboard == nil ? .primary : .secondary)
                    .frame(width: 24, height: 24)
                    .background {
                        if viewModel.selectedPinboard == nil {
                            Circle()
                                .fill(Color.primary.opacity(0.11))
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Clipboard"))

            ForEach(viewModel.pinboards) { board in
                CompactPinboardDotButton(
                    pinboard: board,
                    isSelected: viewModel.selectedPinboard == board,
                    viewModel: viewModel
                )
            }
        }
    }

    // MARK: - Right Controls Cluster

    private var rightControlsCluster: some View {
        HStack(spacing: 8) {
            if !hasAccessibilityPermission && settings.pasteAutomatically {
                Button {
                    AppEventBus.shared.hideHistoryPanel()
                    AccessibilityPermissionGuideController.shared.showGuide()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("Enable Paste")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Accessibility permission required to paste directly — click for setup guide & System Settings link"))
            }

            if viewModel.clipboardMonitor.isPaused {
                Button {
                    viewModel.clipboardMonitor.isPaused = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text("Paused")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Resume Clipboard Monitoring"))
            }

            if pasteStack.isActive || !pasteStack.items.isEmpty {
                Button {
                    AppEventBus.shared.togglePasteStack()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 11))
                        Text("\(pasteStack.items.count)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(pasteStack.isActive ? .white : .primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        Capsule()
                            .fill(
                                pasteStack.isActive
                                    ? (Color(hex: "#0A84FF") ?? .accentColor)
                                    : Color.primary.opacity(0.11)
                            )
                    }
                }
                .buttonStyle(.plain)
                .help(String(localized: "Toggle Paste Stack (⇧⌘C)"))
            }

            overflowMenuButton
        }
        .fixedSize()
    }

    private var overflowMenuButton: some View {
        Menu {
            Button {
                AppEventBus.shared.openNewTextItem()
            } label: {
                Label("New Text Item...", systemImage: "square.and.pencil")
            }

            Button {
                AppEventBus.shared.togglePasteStack()
            } label: {
                Label("Open Paste Stack", systemImage: "square.stack.3d.up")
            }

            Divider()

            Toggle("Plain Text Mode", isOn: $settings.plainTextMode)
            Toggle("Compact Mode", isOn: $settings.compactMode)
            Toggle(
                "Pause Clipboard",
                isOn: Binding(
                    get: { viewModel.clipboardMonitor.isPaused },
                    set: { viewModel.clipboardMonitor.isPaused = $0 }
                )
            )

            Divider()

            Button(role: .destructive) {
                if let onClearHistory {
                    onClearHistory()
                } else {
                    showClearHistoryConfirmation = true
                }
            } label: {
                Label("Clear Clipboard History...", systemImage: "trash")
            }

            Button {
                onSettings()
            } label: {
                Label("Settings...", systemImage: "gearshape")
            }

            Button {
                AppEventBus.shared.hideHistoryPanel()
                UpdateWindowController.shared.showAndCheck(triggerCheck: updater.availableUpdate == nil)
            } label: {
                if let update = updater.availableUpdate {
                    Label("Update to v\(update.version.raw)…", systemImage: "arrow.down.circle.fill")
                } else {
                    Label("Check for Updates...", systemImage: "arrow.triangle.2.circlepath")
                }
            }

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "More Options"))
    }
}

// MARK: - Clipboard Tab Pill

private struct ClipboardTabPill: View {
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                Text("Clipboard")
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                Capsule()
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.11)
                            : (isHovered ? Color.primary.opacity(0.05) : Color.clear)
                    )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .fixedSize()
    }
}

// MARK: - Pinboard Tab Pill (with Drag-and-Drop + Context Menu + Rename Popover)

private struct PinboardTabPill: View {
    @ObservedObject var pinboard: Pinboard
    let index: Int
    let totalCount: Int
    let isSelected: Bool
    @ObservedObject var viewModel: HistoryViewModel

    @State private var isHovered = false
    @State private var isDropTargeted = false
    @State private var isRenamePopoverPresented = false

    var body: some View {
        Button {
            viewModel.selectPinboard(pinboard)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(pinboard.swiftUIColor)
                    .frame(width: 8, height: 8)

                Text(pinboard.name)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                Capsule()
                    .fill(backgroundFill)
            }
            .overlay {
                if isDropTargeted {
                    Capsule()
                        .strokeBorder(pinboard.swiftUIColor, lineWidth: 1.5)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .onDrop(of: [.item, .fileURL, .image, .url, .plainText, .utf8PlainText], isTargeted: $isDropTargeted) { providers in
            handlePinboardDropProviders(providers, onto: pinboard, historyManager: viewModel.historyManager)
        }
        .contextMenu {
            Button {
                isRenamePopoverPresented = true
            } label: {
                Label("Rename Pinboard...", systemImage: "pencil")
            }

            Menu {
                ForEach(PinboardColor.allCases) { color in
                    Button {
                        viewModel.historyManager.updatePinboardColor(pinboard, colorHex: color.rawValue)
                    } label: {
                        HStack {
                            Text(color.displayName)
                            if pinboard.pinboardColor == color {
                                Spacer()
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label("Color", systemImage: "paintpalette")
            }

            Button {
                viewModel.historyManager.movePinboard(from: index, to: index - 1)
            } label: {
                Label("Move Left", systemImage: "arrow.left")
            }
            .disabled(index <= 0)

            Button {
                viewModel.historyManager.movePinboard(from: index, to: index + 1)
            } label: {
                Label("Move Right", systemImage: "arrow.right")
            }
            .disabled(index >= totalCount - 1)

            Divider()

            Button(role: .destructive) {
                let wasSelected = (viewModel.selectedPinboard == pinboard)
                viewModel.historyManager.deletePinboard(pinboard)
                if wasSelected {
                    viewModel.selectClipboardTab()
                }
            } label: {
                Label("Delete Pinboard", systemImage: "trash")
            }
        }
        .popover(isPresented: $isRenamePopoverPresented, arrowEdge: .bottom) {
            RenamePinboardPopover(
                pinboard: pinboard,
                onSave: { newName, newColor in
                    viewModel.historyManager.renamePinboard(pinboard, newName: newName)
                    viewModel.historyManager.updatePinboardColor(pinboard, colorHex: newColor.rawValue)
                    isRenamePopoverPresented = false
                },
                onCancel: {
                    isRenamePopoverPresented = false
                }
            )
        }
        .onChange(of: viewModel.pinboardToEdit) { _, target in
            if target == pinboard {
                isRenamePopoverPresented = true
                viewModel.pinboardToEdit = nil
            }
        }
    }

    private var backgroundFill: Color {
        if isDropTargeted {
            return pinboard.swiftUIColor.opacity(0.25)
        }
        if isSelected {
            return Color.primary.opacity(0.11)
        }
        if isHovered {
            return Color.primary.opacity(0.05)
        }
        return Color.clear
    }
}

// MARK: - Compact Pinboard Dot Button (Search Active Mode)

private struct CompactPinboardDotButton: View {
    @ObservedObject var pinboard: Pinboard
    let isSelected: Bool
    @ObservedObject var viewModel: HistoryViewModel

    @State private var isDropTargeted = false

    var body: some View {
        Button {
            viewModel.selectPinboard(pinboard)
        } label: {
            ZStack {
                if isDropTargeted {
                    Circle()
                        .fill(pinboard.swiftUIColor.opacity(0.25))
                        .frame(width: 22, height: 22)
                } else if isSelected {
                    Circle()
                        .fill(Color.primary.opacity(0.11))
                        .frame(width: 22, height: 22)
                }

                Circle()
                    .fill(pinboard.swiftUIColor)
                    .frame(width: 10, height: 10)
                    .overlay {
                        if isSelected {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.2)
                        }
                    }
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(pinboard.name)
        .accessibilityLabel(pinboard.name)
        .onDrop(of: [.item, .fileURL, .image, .url, .plainText, .utf8PlainText], isTargeted: $isDropTargeted) { providers in
            handlePinboardDropProviders(providers, onto: pinboard, historyManager: viewModel.historyManager)
        }
    }
}

// MARK: - Shared Drop Provider Extraction (Files, Images, Links & Text)

func handlePinboardDropProviders(
    _ providers: [NSItemProvider],
    onto pinboard: Pinboard,
    historyManager: ClipboardHistoryManager
) -> Bool {
    // 1. Fast-path for in-app drags of any card type (Image, File, Rich Text, Link, Color)
    if let draggedItem = PasteDragSession.draggedItem, !draggedItem.isDeleted {
        historyManager.addItem(draggedItem, to: pinboard)
        PasteDragSession.draggedItem = nil
        return true
    }

    // 2. External File URL drops (Finder single or multi-file drop)
    let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    if !fileProviders.isEmpty {
        let lock = NSLock()
        var collectedURLs: [URL] = []
        let group = DispatchGroup()

        for fp in fileProviders {
            group.enter()
            fp.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { reading, _ in
                defer { group.leave() }
                let resolved: URL?
                if let url = reading as? URL {
                    resolved = url
                } else if let data = reading as? Data {
                    resolved = URL(dataRepresentation: data, relativeTo: nil)
                } else if let str = reading as? String {
                    resolved = URL(string: str)
                } else {
                    resolved = nil
                }
                if let url = resolved, url.isFileURL {
                    lock.lock()
                    collectedURLs.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            _ = TopBarView.handleFileDrop(urls: collectedURLs, onto: pinboard, in: historyManager)
        }
        return true
    }

    // 3. External Image drops (Safari, Preview, Photos)
    if let imageProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
        imageProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            guard let data, !data.isEmpty else { return }
            DispatchQueue.main.async {
                _ = TopBarView.handleImageDrop(imageData: data, onto: pinboard, in: historyManager)
            }
        }
        return true
    }

    // 4. External Web URL drops
    if let urlProvider = providers.first(where: {
        $0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            && !$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }) {
        urlProvider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { reading, _ in
            let urlStr: String?
            if let url = reading as? URL {
                urlStr = url.absoluteString
            } else if let data = reading as? Data {
                urlStr = URL(dataRepresentation: data, relativeTo: nil)?.absoluteString ?? String(data: data, encoding: .utf8)
            } else {
                urlStr = reading as? String
            }
            guard let urlStr, !urlStr.isEmpty else { return }
            DispatchQueue.main.async {
                TopBarView.handleDrop(text: urlStr, onto: pinboard, in: historyManager)
            }
        }
        return true
    }

    // 5. Plain text drops
    guard let provider = providers.first(where: {
        $0.canLoadObject(ofClass: NSString.self)
            || $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
            || $0.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
    }) else {
        return false
    }

    if provider.canLoadObject(ofClass: NSString.self) {
        _ = provider.loadObject(ofClass: NSString.self) { reading, _ in
            guard let droppedText = reading as? String else { return }
            DispatchQueue.main.async {
                TopBarView.handleDrop(text: droppedText, onto: pinboard, in: historyManager)
            }
        }
        return true
    }

    let typeID = provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
        ? UTType.utf8PlainText.identifier
        : UTType.plainText.identifier

    provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
        let text: String?
        if let str = item as? String {
            text = str
        } else if let data = item as? Data {
            text = String(data: data, encoding: .utf8)
        } else {
            text = nil
        }

        guard let droppedText = text else { return }
        DispatchQueue.main.async {
            TopBarView.handleDrop(text: droppedText, onto: pinboard, in: historyManager)
        }
    }
    return true
}

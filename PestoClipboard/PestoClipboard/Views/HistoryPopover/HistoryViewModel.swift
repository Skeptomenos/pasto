import AppKit
import Combine
import SwiftUI

/// Represents a distinct source application available in Power Search filters.
struct SourceAppFilterOption: Identifiable, Hashable {
    let id: String
    let name: String
    let bundleID: String?
    let bundlePath: String?

    var icon: NSImage? {
        SourceAppHelper.shared.icon(bundleID: bundleID, bundlePath: bundlePath)
    }
}

@MainActor
class HistoryViewModel: ObservableObject {
    // MARK: - Dependencies

    let historyManager: ClipboardHistoryManager
    var clipboardMonitor: ClipboardMonitor
    var settings: SettingsManager

    // MARK: - Published State

    @Published var searchText: String = ""
    @Published var selectedIndex: Int = 0
    @Published var showStarredOnly: Bool = false
    @Published var itemToEdit: ClipboardItem?

    // MARK: - Paste UI & Power Search State

    /// Active Pinboard tab (`nil` means the main "Clipboard" rolling timeline tab).
    @Published var selectedPinboard: Pinboard?
    @Published var isSearchActive: Bool = false
    @Published var selectedKindFilter: PasteCardKind?
    @Published var selectedAppFilter: String?
    @Published var selectedDateFilter: HistoryDateFilter?

    /// Modals & Overlays
    @Published var itemToPreview: ClipboardItem?
    @Published var itemToRename: ClipboardItem?
    @Published var isCreatingNewItem: Bool = false
    @Published var isCreatingPinboard: Bool = false
    @Published var pendingItemForNewPinboard: ClipboardItem?
    @Published var pinboardToEdit: Pinboard?

    /// Name of the frontmost app that Paste will paste back into (e.g., "Safari", "Mail", "Xcode").
    @Published var targetApplicationName: String?

    // Internal state for scroll & click behavior
    var suppressScrollToTop: Bool = false
    var pasteboard: NSPasteboard = .general
    var targetAppProvider: (() -> NSRunningApplication?)?
    var onPrepareForPaste: (() -> NSRunningApplication?)?
    var pasteSimulator: ((NSRunningApplication?) -> Void)?

    /// Incremented only on keyboard / filter / tab navigation so mouse single-clicks
    /// never scroll the clicked card out from under the pointer before a double-click's 2nd click.
    @Published private(set) var selectionScrollTrigger: Int = 0

    private var lastClickedItemID: UUID?
    private var lastClickTimestamp: TimeInterval = 0
    private var lastPastedTimestamp: TimeInterval = 0

    // MARK: - Decorator Cache

    private var decoratorCache: [UUID: ClipboardItemDecorator] = [:]
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Computed Properties

    var pinboards: [Pinboard] {
        historyManager.pinboards
    }

    var hasActiveFilters: Bool {
        !searchText.isEmpty
            || showStarredOnly
            || selectedKindFilter != nil
            || selectedAppFilter != nil
            || selectedDateFilter != nil
    }

    /// Unique source applications seen in history for smart filter pills.
    var availableSourceApps: [SourceAppFilterOption] {
        var seen = Set<String>()
        var options: [SourceAppFilterOption] = []
        for item in historyManager.items {
            guard let name = item.sourceAppName, !name.isEmpty else { continue }
            let key = item.sourceAppBundleID ?? name
            if seen.insert(key).inserted {
                options.append(SourceAppFilterOption(
                    id: key,
                    name: name,
                    bundleID: item.sourceAppBundleID,
                    bundlePath: item.sourceAppPath
                ))
            }
        }
        return options.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var filteredItems: [ClipboardItem] {
        var result = historyManager.items

        // 1. Pinboard or legacy Starred scope
        if let activePinboard = selectedPinboard {
            if activePinboard.isDeleted || activePinboard.managedObjectContext == nil {
                // Pinboard was deleted; fall back gracefully
            } else {
                result = result.filter { ($0.pinboards ?? []).contains(activePinboard) }
            }
        } else if showStarredOnly {
            result = result.filter { $0.isPinned }
        }

        // 2. Semantic Card Kind filter (Text, Link, Image, File, Color, Code)
        if let kind = selectedKindFilter {
            result = result.filter { $0.cardKind == kind }
        }

        // 3. Source Application filter
        if let appKey = selectedAppFilter {
            result = result.filter {
                ($0.sourceAppBundleID == appKey) || ($0.sourceAppName == appKey)
            }
        }

        // 4. Date range filter
        if let dateFilter = selectedDateFilter {
            result = result.filter { dateFilter.matches($0.createdAt) }
        }

        return result
    }

    /// Returns filtered items wrapped in cached decorators for smooth 60fps horizontal scrolling.
    var filteredDecorators: [ClipboardItemDecorator] {
        let items = filteredItems
        var result: [ClipboardItemDecorator] = []
        result.reserveCapacity(items.count)

        for item in items {
            if let existing = decoratorCache[item.id] {
                result.append(existing)
            } else {
                let decorator = ClipboardItemDecorator(item: item)
                decoratorCache[item.id] = decorator
                result.append(decorator)
            }
        }

        // Keep decorators for items still in store or active query
        let validIds = Set(historyManager.items.map { $0.id })
        decoratorCache = decoratorCache.filter { validIds.contains($0.key) }

        return result
    }

    var selectedItem: ClipboardItem? {
        guard selectedIndex >= 0, selectedIndex < filteredItems.count else { return nil }
        return filteredItems[selectedIndex]
    }

    var selectedDecorator: ClipboardItemDecorator? {
        guard selectedIndex >= 0, selectedIndex < filteredDecorators.count else { return nil }
        return filteredDecorators[selectedIndex]
    }

    var hasError: Bool {
        historyManager.lastError != nil
    }

    var pasteActionTitle: String {
        if let appName = targetApplicationName, !appName.isEmpty {
            return "Paste to \(appName)"
        }
        return String(localized: "Paste")
    }

    // MARK: - Initialization

    init(
        historyManager: ClipboardHistoryManager,
        clipboardMonitor: ClipboardMonitor,
        settings: SettingsManager = .shared
    ) {
        self.historyManager = historyManager
        self.clipboardMonitor = clipboardMonitor
        self.settings = settings

        setupBindings()
    }

    private func setupBindings() {
        Publishers.Merge4(
            historyManager.objectWillChange.map { _ in () },
            clipboardMonitor.$isPaused.map { _ in () },
            settings.$plainTextMode.map { _ in () },
            settings.$compactMode.map { _ in () }
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let pinboard = self.selectedPinboard,
                   (pinboard.isDeleted || !self.historyManager.pinboards.contains(pinboard)) {
                    self.selectedPinboard = nil
                }
                for decorator in self.decoratorCache.values {
                    decorator.refreshMetadata()
                }
                self.objectWillChange.send()
            }
        }
        .store(in: &cancellables)

        setupSearchBinding()
    }

    private func setupSearchBinding() {
        $searchText
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] query in
                guard let self else { return }
                if query.isEmpty {
                    self.historyManager.fetchItems()
                    if self.selectedIndex < 0 && !self.filteredItems.isEmpty {
                        self.selectedIndex = 0
                    }
                } else {
                    self.historyManager.searchItems(query: query)
                    self.selectedIndex = self.filteredItems.isEmpty ? -1 : 0
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Pinboard Navigation

    func selectClipboardTab() {
        selectedPinboard = nil
        selectedIndex = filteredItems.isEmpty ? -1 : 0
        selectionScrollTrigger += 1
    }

    func selectPinboard(_ pinboard: Pinboard?) {
        selectedPinboard = pinboard
        selectedIndex = filteredItems.isEmpty ? -1 : 0
        selectionScrollTrigger += 1
    }

    /// Click-to-filter toggle (3A): clicking a Pinboard selects it; clicking the active Pinboard
    /// a second time returns to the full `Clipboard` history view.
    func togglePinboardFilter(_ pinboard: Pinboard) {
        if selectedPinboard == pinboard {
            selectClipboardTab()
        } else {
            selectPinboard(pinboard)
        }
    }

    func presentCreatePinboard(with initialItem: ClipboardItem? = nil) {
        pendingItemForNewPinboard = initialItem
        isCreatingPinboard = true
    }

    func selectNextPinboard() {
        let boards = pinboards
        guard !boards.isEmpty else { return }
        if let current = selectedPinboard, let idx = boards.firstIndex(of: current) {
            if idx + 1 < boards.count {
                selectPinboard(boards[idx + 1])
            } else {
                selectClipboardTab()
            }
        } else {
            selectPinboard(boards[0])
        }
    }

    func selectPreviousPinboard() {
        let boards = pinboards
        guard !boards.isEmpty else { return }
        if let current = selectedPinboard, let idx = boards.firstIndex(of: current) {
            if idx > 0 {
                selectPinboard(boards[idx - 1])
            } else {
                selectClipboardTab()
            }
        } else {
            selectPinboard(boards.last)
        }
    }

    // MARK: - Search & Filter Helpers

    func activateSearch() {
        isSearchActive = true
    }

    func deactivateSearchAndClear() {
        searchText = ""
        showStarredOnly = false
        selectedKindFilter = nil
        selectedAppFilter = nil
        selectedDateFilter = nil
        isSearchActive = false
        historyManager.fetchItems()
        selectedIndex = filteredItems.isEmpty ? -1 : 0
        selectionScrollTrigger += 1
    }

    func clearAllFilters() {
        searchText = ""
        showStarredOnly = false
        selectedKindFilter = nil
        selectedAppFilter = nil
        selectedDateFilter = nil
        historyManager.fetchItems()
    }

    // MARK: - Selection Actions

    func moveSelection(by delta: Int) {
        guard !filteredItems.isEmpty else { return }

        if selectedIndex < 0 {
            selectedIndex = delta > 0 ? 0 : filteredItems.count - 1
        } else {
            let newIndex = selectedIndex + delta
            if newIndex >= 0 && newIndex < filteredItems.count {
                selectedIndex = newIndex
            }
        }

        // Keep Quick Look preview synced as arrow keys move across cards!
        if itemToPreview != nil, let nextItem = selectedItem {
            itemToPreview = nextItem
        }
        selectionScrollTrigger += 1
    }

    func adjustSelectionAfterItemsChange() {
        if filteredDecorators.isEmpty {
            selectedIndex = 0
        } else if selectedIndex >= filteredDecorators.count {
            selectedIndex = max(0, filteredDecorators.count - 1)
        } else if selectedIndex < 0 {
            selectedIndex = 0
        }
    }

    func cleanupAllDecoratorImages() {
        for decorator in decoratorCache.values {
            decorator.cleanupImages()
        }
    }

    // MARK: - Quick Look, Edit, Rename, Paste Stack

    func toggleQuickLookForSelected() {
        if itemToPreview != nil {
            itemToPreview = nil
        } else if let selected = selectedItem {
            itemToPreview = selected
        }
    }

    func triggerRenameForSelected() {
        guard let selected = selectedItem else { return }
        itemToRename = selected
    }

    func triggerEditForSelected() {
        guard let selected = selectedItem,
              (selected.itemType == .text || selected.itemType == .rtf) else { return }
        itemToEdit = selected
    }

    func addToPasteStack(_ item: ClipboardItem) {
        PasteStackManager.shared.startStack(with: [item])
    }

    // MARK: - Clipboard Actions

    func copyToClipboard(_ item: ClipboardItem, asPlainText: Bool = false) {
        PasteHelper.writeToClipboard(
            item: item,
            pasteboard: pasteboard,
            asPlainText: asPlainText
        )
        historyManager.moveToTop(item)
    }

    func pasteItem(_ item: ClipboardItem, asPlainText: Bool, onDismiss: () -> Void) {
        let resolvedTargetApp = onPrepareForPaste?()
            ?? targetAppProvider?()
            ?? SourceAppHelper.shared.resolveTargetApplication()

        PasteHelper.writeToClipboard(
            item: item,
            pasteboard: pasteboard,
            asPlainText: asPlainText
        )

        if settings.soundEffectsEnabled {
            NSSound(named: "Pop")?.play()
        }

        historyManager.moveToTop(item)
        itemToPreview = nil
        selectedIndex = 0
        resetClickTracking()
        onDismiss()
        simulatePaste(into: resolvedTargetApp)
    }

    func pasteSelectedItem(asPlainText: Bool, onDismiss: () -> Void) {
        guard selectedIndex >= 0, selectedIndex < filteredItems.count else { return }
        pasteItem(filteredItems[selectedIndex], asPlainText: asPlainText, onDismiss: onDismiss)
    }

    func pasteItemAtIndex(_ index: Int, asPlainText: Bool, onDismiss: () -> Void) {
        guard index >= 0, index < filteredItems.count else { return }
        selectedIndex = index
        pasteItem(filteredItems[index], asPlainText: asPlainText, onDismiss: onDismiss)
    }

    private func simulatePaste(into targetApp: NSRunningApplication?) {
        if let pasteSimulator {
            pasteSimulator(targetApp)
            return
        }
        PasteHelper.activateAndSimulatePaste(targetApp: targetApp)
    }

    // MARK: - Delete Actions

    func deleteSelectedItem() {
        guard selectedIndex >= 0, selectedIndex < filteredItems.count else { return }

        let item = filteredItems[selectedIndex]
        suppressScrollToTop = true

        // When viewing a Pinboard, Delete unpins the item from that Pinboard (keeping it in History);
        // when viewing Clipboard History, Delete permanently deletes the item!
        if let activePinboard = selectedPinboard {
            historyManager.removeItem(item, from: activePinboard)
        } else {
            historyManager.deleteItem(item)
        }

        if itemToPreview?.id == item.id {
            itemToPreview = nil
        }
    }

    // MARK: - Item Tap & Double-Tap Handlers

    func resetClickTracking() {
        lastClickedItemID = nil
        lastClickTimestamp = 0
    }

    func resetAllClickState() {
        lastClickedItemID = nil
        lastClickTimestamp = 0
        lastPastedTimestamp = 0
    }

    func selectCard(at index: Int) {
        guard index >= 0, index < filteredItems.count else { return }
        selectedIndex = index
        if itemToPreview != nil {
            itemToPreview = filteredItems[index]
        }
    }

    /// Handles a mouse click on a card/row: immediate 0ms selection on single-click,
    /// and explicit paste into the active app on double-click (immune to `.onDrag` conflicts).
    /// - Returns: `true` if recognized as a double-click (pasted), `false` if single-click (selected).
    @discardableResult
    func handleCardClick(
        at index: Int,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        doubleClickInterval: TimeInterval = NSEvent.doubleClickInterval,
        eventClickCount: Int? = NSApp?.currentEvent?.clickCount,
        asPlainText: Bool? = nil,
        onDismiss: () -> Void
    ) -> Bool {
        guard index >= 0, index < filteredItems.count else { return false }
        let item = filteredItems[index]

        let recentlyPasted =
            lastPastedTimestamp > 0
            && now >= lastPastedTimestamp
            && (now - lastPastedTimestamp) <= doubleClickInterval

        if recentlyPasted && (eventClickCount ?? 1) >= 3 {
            selectCard(at: index)
            return false
        }

        let isSameItemWithinInterval =
            lastClickedItemID == item.id
            && lastClickTimestamp > 0
            && now >= lastClickTimestamp
            && (now - lastClickTimestamp) <= doubleClickInterval

        let isCoalescedSystemDoubleClick =
            (eventClickCount ?? 1) == 2
            && !recentlyPasted
            && (lastClickedItemID == nil
                || lastClickedItemID == item.id
                || (now - lastClickTimestamp) > doubleClickInterval)

        if isSameItemWithinInterval || isCoalescedSystemDoubleClick {
            lastPastedTimestamp = now
            handleCardDoubleClick(at: index, asPlainText: asPlainText, onDismiss: onDismiss)
            return true
        }

        lastClickedItemID = item.id
        lastClickTimestamp = now
        selectCard(at: index)
        return false
    }

    /// Explicit double-click action: always pastes the item into the target app right now,
    /// even when `settings.pasteAutomatically` is disabled.
    func handleCardDoubleClick(at index: Int, asPlainText: Bool? = nil, onDismiss: () -> Void) {
        guard index >= 0, index < filteredItems.count else { return }
        resetClickTracking()
        selectedIndex = index
        let item = filteredItems[index]
        let plain = asPlainText ?? settings.plainTextMode
        pasteItem(item, asPlainText: plain, onDismiss: onDismiss)
    }

    func activateSelectedItem(asPlainText: Bool? = nil, onDismiss: () -> Void) {
        guard selectedIndex >= 0, selectedIndex < filteredItems.count else { return }
        handleItemActivate(at: selectedIndex, asPlainText: asPlainText, onDismiss: onDismiss)
    }

    func handleItemActivate(at index: Int, asPlainText: Bool? = nil, onDismiss: () -> Void) {
        guard index >= 0, index < filteredItems.count else { return }
        selectedIndex = index
        let item = filteredItems[index]
        let plain = asPlainText ?? settings.plainTextMode

        if settings.pasteAutomatically {
            pasteItem(item, asPlainText: plain, onDismiss: onDismiss)
        } else {
            copyToClipboard(item, asPlainText: plain)
            resetClickTracking()
            onDismiss()
        }
    }

    /// Legacy compatibility handler
    func handleItemTap(at index: Int, onDismiss: () -> Void) {
        handleItemActivate(at: index, onDismiss: onDismiss)
    }

    // MARK: - Panel Events

    func onPanelShow(previousAppName: String? = nil) {
        resetClickTracking()
        if let previousAppName {
            targetApplicationName = previousAppName
        }
        if !searchText.isEmpty {
            historyManager.searchItems(query: searchText)
        }
        if !filteredItems.isEmpty && (selectedIndex < 0 || selectedIndex >= filteredItems.count) {
            selectedIndex = 0
        }
        selectionScrollTrigger += 1
    }

    func clearError() {
        historyManager.lastError = nil
    }
}

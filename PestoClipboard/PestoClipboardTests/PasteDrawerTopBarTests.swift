import AppKit
import Combine
import SwiftUI
import Testing
@testable import Pesto_Clipboard

@MainActor
struct PasteDrawerTopBarTests {

    private func createManager() -> ClipboardHistoryManager {
        ClipboardHistoryManager(
            persistenceController: PersistenceController(inMemory: true),
            maxItems: 200
        )
    }

    // MARK: - FloatingPanel Bottom Drawer Geometry Tests

    @Test func dockedFrameSpansScreenWithInsetsAndClampedHeight() {
        let screenVisible = NSRect(x: 100, y: 50, width: 1440, height: 900)

        let normalFrame = FloatingPanel.dockedFrame(for: screenVisible, desiredHeight: 306)
        #expect(normalFrame.minX == 100 + Constants.drawerHorizontalInset)
        #expect(normalFrame.width == 1440 - (Constants.drawerHorizontalInset * 2))
        #expect(normalFrame.minY == 50 + Constants.drawerBottomInset)
        #expect(normalFrame.height == 306)

        // Too small height clamps to minDrawerHeight
        let minFrame = FloatingPanel.dockedFrame(for: screenVisible, desiredHeight: 80)
        #expect(minFrame.height == Constants.minDrawerHeight)

        // Too large height clamps to maxDrawerHeight
        let maxFrame = FloatingPanel.dockedFrame(for: screenVisible, desiredHeight: 900)
        #expect(maxFrame.height == Constants.maxDrawerHeight)
    }

    @Test func floatingPanelDisablesBackgroundDragAndSyncsSharingType() {
        let originalSharing = SettingsManager.shared.showDuringScreenSharing
        let originalHeight = SettingsManager.shared.drawerHeight
        defer {
            SettingsManager.shared.showDuringScreenSharing = originalSharing
            SettingsManager.shared.drawerHeight = originalHeight
        }

        SettingsManager.shared.showDuringScreenSharing = false
        let panel = FloatingPanel(contentView: Text("Test"))

        #expect(panel.isMovableByWindowBackground == false)
        #expect(panel.sharingType == .none)

        panel.updateDrawerHeight(360)
        #expect(SettingsManager.shared.drawerHeight == 360)
        #expect(panel.frame.height == 360)

        panel.updateDrawerHeight(999)
        #expect(SettingsManager.shared.drawerHeight == Double(Constants.maxDrawerHeight))
        #expect(panel.frame.height == Constants.maxDrawerHeight)
    }

    // MARK: - EventMonitorManager Dismissal Tests

    @Test func clickOutsideDismissesOnlyWhenOutsidePanelAndOtherVisibleAppWindows() {
        let panelFrame = NSRect(x: 12, y: 10, width: 1416, height: 306)
        let quickLookFrame = NSRect(x: 400, y: 380, width: 520, height: 420)
        let pasteStackFrame = NSRect(x: 1080, y: 400, width: 320, height: 460)
        let otherWindows = [quickLookFrame, pasteStackFrame]

        // Inside the bottom drawer -> do NOT dismiss
        #expect(
            EventMonitorManager.shouldDismiss(
                screenPoint: NSPoint(x: 300, y: 150),
                panelFrame: panelFrame,
                otherVisibleWindowFrames: otherWindows
            ) == false
        )

        // Inside Quick Look window -> do NOT dismiss
        #expect(
            EventMonitorManager.shouldDismiss(
                screenPoint: NSPoint(x: 500, y: 500),
                panelFrame: panelFrame,
                otherVisibleWindowFrames: otherWindows
            ) == false
        )

        // Inside Paste Stack window -> do NOT dismiss
        #expect(
            EventMonitorManager.shouldDismiss(
                screenPoint: NSPoint(x: 1200, y: 600),
                panelFrame: panelFrame,
                otherVisibleWindowFrames: otherWindows
            ) == false
        )

        // Outside both drawer and all secondary windows -> dismiss
        #expect(
            EventMonitorManager.shouldDismiss(
                screenPoint: NSPoint(x: 50, y: 700),
                panelFrame: panelFrame,
                otherVisibleWindowFrames: otherWindows
            ) == true
        )
    }

    // MARK: - TopBarView Drag-and-Drop & Resize Tests

    @Test func droppingItemUUIDPinsExistingItemToPinboard() {
        let manager = createManager()
        let board = manager.createPinboard(name: "Useful Links", colorHex: PinboardColor.red.rawValue)
        let item = manager.addTextItem("https://pasteapp.io", rtfData: nil, sourceApp: nil)!

        #expect(manager.isItem(item, in: board) == false)

        let handled = TopBarView.handleDrop(text: item.id.uuidString, onto: board, in: manager)
        #expect(handled == true)
        #expect(manager.isItem(item, in: board) == true)
        #expect(manager.items.count == 1)
    }

    @Test func droppingRawTextCreatesAndPinsNewItemToPinboard() {
        let manager = createManager()
        let board = manager.createPinboard(name: "Notes", colorHex: PinboardColor.yellow.rawValue)

        let handled = TopBarView.handleDrop(text: "Fresh dragged snippet", onto: board, in: manager)
        #expect(handled == true)
        #expect(manager.items.count == 1)
        #expect(manager.items.first?.textContent == "Fresh dragged snippet")
        #expect(manager.items.first?.isPinned == true)
        #expect(board.items?.count == 1)

        // Empty or whitespace-only drops are rejected
        #expect(TopBarView.handleDrop(text: "   \n  ", onto: board, in: manager) == false)
    }

    @Test func topResizeHandleClampsHeightAcrossDragDelta() {
        #expect(TopBarView.clampedDrawerHeight(startHeight: 306, verticalDelta: 40) == 346)
        #expect(TopBarView.clampedDrawerHeight(startHeight: 306, verticalDelta: -500) == Constants.minDrawerHeight)
        #expect(TopBarView.clampedDrawerHeight(startHeight: 306, verticalDelta: 500) == Constants.maxDrawerHeight)
    }

    // MARK: - Power Search Tests

    @Test func powerSearchResolvesSourceAppAndDeactivateClearsAllFilters() {
        let manager = createManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let viewModel = HistoryViewModel(historyManager: manager, clipboardMonitor: monitor)

        let safari = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari", bundlePath: nil, colorHex: "#0A84FF")
        manager.addTextItem("https://apple.com", rtfData: nil, sourceApp: safari)

        viewModel.activateSearch()
        viewModel.searchText = "apple"
        viewModel.selectedKindFilter = .link
        viewModel.selectedAppFilter = "com.apple.Safari"
        viewModel.selectedDateFilter = .today

        let resolved = PowerSearchBar.resolveSelectedAppOption(
            selectedAppKey: viewModel.selectedAppFilter,
            availableApps: viewModel.availableSourceApps
        )
        #expect(resolved?.name == "Safari")
        #expect(viewModel.isSearchActive == true)
        #expect(viewModel.hasActiveFilters == true)

        viewModel.deactivateSearchAndClear()
        #expect(viewModel.isSearchActive == false)
        #expect(viewModel.searchText.isEmpty)
        #expect(viewModel.selectedKindFilter == nil)
        #expect(viewModel.selectedAppFilter == nil)
        #expect(viewModel.selectedDateFilter == nil)
    }

    // MARK: - StatusBarController Context Menu & Hotkey Tests

    @Test func statusBarContextMenuReflectsToggleStates() {
        let originalPlain = SettingsManager.shared.plainTextMode
        let originalCompact = SettingsManager.shared.compactMode
        let originalPaused = SettingsManager.shared.isPaused
        defer {
            SettingsManager.shared.plainTextMode = originalPlain
            SettingsManager.shared.compactMode = originalCompact
            SettingsManager.shared.isPaused = originalPaused
        }

        let manager = createManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        monitor.isPaused = true
        SettingsManager.shared.plainTextMode = true
        SettingsManager.shared.compactMode = false

        let controller = StatusBarController(historyManager: manager, clipboardMonitor: monitor)
        let menu = controller.buildContextMenu()
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)

        #expect(titles.contains(String(localized: "Show Clipboard")))
        #expect(titles.contains(String(localized: "Open Paste Stack")))
        #expect(titles.contains(String(localized: "New Text Item...")))
        #expect(titles.contains(String(localized: "Pause Clipboard")))
        #expect(titles.contains(String(localized: "Plain Text Mode")))
        #expect(titles.contains(String(localized: "Compact Mode")))
        #expect(titles.contains(String(localized: "Settings...")))
        #expect(titles.contains(String(localized: "About Pasto")))
        #expect(titles.contains(String(localized: "Quit")))

        let pauseItem = menu.items.first { $0.title == String(localized: "Pause Clipboard") }
        let plainItem = menu.items.first { $0.title == String(localized: "Plain Text Mode") }
        let compactItem = menu.items.first { $0.title == String(localized: "Compact Mode") }

        #expect(pauseItem?.state == .on)
        #expect(plainItem?.state == .on)
        #expect(compactItem?.state == .off)
    }

    @Test func handleGlobalHotkeyCyclesPinboardWhenVisibleAndSettingEnabled() {
        let originalCycle = SettingsManager.shared.cyclePinboardsOnRepeatShortcut
        defer {
            SettingsManager.shared.cyclePinboardsOnRepeatShortcut = originalCycle
        }

        let manager = createManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let controller = StatusBarController(historyManager: manager, clipboardMonitor: monitor)

        var cycledCount = 0
        let cancellable = AppEventBus.shared.publisher(for: .cycleNextPinboard)
            .sink { cycledCount += 1 }
        defer { cancellable.cancel() }

        SettingsManager.shared.cyclePinboardsOnRepeatShortcut = true
        controller.showPanel()
        #expect(controller.isPanelVisible == true)

        controller.handleGlobalHotkey()
        #expect(cycledCount == 1)
        #expect(controller.isPanelVisible == true)

        controller.hidePanel()
    }

    // MARK: - Pinboard Filter Toggle & Modal Window Tests

    @Test func clickingPinboardPillTogglesBetweenFilteredListAndAllClipboardItems() {
        let manager = createManager()
        let monitor = ClipboardMonitor(historyManager: manager)
        let viewModel = HistoryViewModel(historyManager: manager, clipboardMonitor: monitor)

        let redBoard = manager.createPinboard(name: "Work", colorHex: PinboardColor.red.rawValue)
        let greenBoard = manager.createPinboard(name: "Personal", colorHex: PinboardColor.green.rawValue)

        let unpinned = manager.addTextItem("Unpinned note", rtfData: nil, sourceApp: nil)!
        let workItem = manager.addTextItem("Work snippet", rtfData: nil, sourceApp: nil)!
        let personalItem = manager.addTextItem("Personal snippet", rtfData: nil, sourceApp: nil)!
        manager.addItem(workItem, to: redBoard)
        manager.addItem(personalItem, to: greenBoard)

        #expect(viewModel.selectedPinboard == nil)
        #expect(viewModel.filteredItems.count == 3)
        #expect(unpinned.categoryColorHex == nil)

        // 1st click on Work -> shows only Work items
        viewModel.togglePinboardFilter(redBoard)
        #expect(viewModel.selectedPinboard == redBoard)
        #expect(viewModel.filteredItems.map(\.id) == [workItem.id])

        // Click on Personal -> switches directly to Personal items
        viewModel.togglePinboardFilter(greenBoard)
        #expect(viewModel.selectedPinboard == greenBoard)
        #expect(viewModel.filteredItems.map(\.id) == [personalItem.id])

        // 2nd click on already-selected Personal -> toggles back to all Clipboard items
        viewModel.togglePinboardFilter(greenBoard)
        #expect(viewModel.selectedPinboard == nil)
        #expect(viewModel.filteredItems.count == 3)
    }

    @Test func createAndEditPinboardModalWindowsPresentCleanlyAboveDrawer() {
        let manager = createManager()
        let item = manager.addTextItem("Save me to a new list", rtfData: nil, sourceApp: nil)!

        let drawer = FloatingPanel(contentView: Color.clear.frame(width: 400, height: 220))
        drawer.showPanel()
        #expect(drawer.isVisible)

        ItemModalsController.shared.showCreatePinboardWindow(
            historyManager: manager,
            initialItem: item
        )

        let createWin = ItemModalsController.shared.activePinboardWindow
        #expect(createWin != nil)
        #expect(createWin?.isVisible == true)
        #expect(createWin?.level == .floating)
        // Ensures clicking inside the New Pinboard modal will NOT dismiss the drawer!
        #expect(FloatingPanel.hasOtherVisibleAppWindow(excluding: drawer))
        createWin?.close()

        let board = manager.createPinboard(name: "Initial", colorHex: PinboardColor.orange.rawValue)
        ItemModalsController.shared.showEditPinboardWindow(for: board, historyManager: manager)

        let editWin = ItemModalsController.shared.activePinboardWindow
        #expect(editWin != nil)
        #expect(editWin?.isVisible == true)
        #expect(editWin?.level == .floating)
        editWin?.close()

        drawer.orderOut(nil)
    }
}

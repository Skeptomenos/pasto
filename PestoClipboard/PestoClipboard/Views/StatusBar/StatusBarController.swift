import AppKit
import Combine
import SwiftUI

class StatusBarController {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var miniPopover: NSPopover?
    private var miniPopoverTargetApp: NSRunningApplication?
    private var eventMonitorManager: EventMonitorManager?
    private var historyManager: ClipboardHistoryManager
    private var clipboardMonitor: ClipboardMonitor
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Exposed Panel Properties & Controls

    var previousAppName: String? {
        targetApplication?.localizedName
    }

    var targetApplication: NSRunningApplication? {
        if isPanelVisible {
            return panel?.targetApplication
        }
        if miniPopover?.isShown == true {
            return SourceAppHelper.shared.resolveTargetApplication(preferred: miniPopoverTargetApp)
        }
        return panel?.targetApplication
            ?? SourceAppHelper.shared.resolveTargetApplication(preferred: miniPopoverTargetApp)
    }

    var isPanelVisible: Bool {
        panel?.isVisible ?? false
    }

    var drawerWindow: NSPanel? {
        panel
    }

    func updateDrawerHeight(_ height: CGFloat) {
        panel.updateDrawerHeight(height)
    }

    // MARK: - Initialization

    init(historyManager: ClipboardHistoryManager, clipboardMonitor: ClipboardMonitor) {
        self.historyManager = historyManager
        self.clipboardMonitor = clipboardMonitor
        setupStatusItem()
        setupPanel()
        setupEventMonitor()
        setupEventSubscriptions()
    }

    private func setupEventSubscriptions() {
        AppEventBus.shared.publisher(for: .hideHistoryPanel)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.hidePanel()
            }
            .store(in: &cancellables)

        AppEventBus.shared.publisher(for: .openHistoryPanel)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.showPanel()
            }
            .store(in: &cancellables)

        clipboardMonitor.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isPaused in
                self?.updateStatusItemIcon(isPaused: isPaused)
            }
            .store(in: &cancellables)
    }

    // MARK: - Status Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            updateStatusItemIcon(isPaused: clipboardMonitor.isPaused)
        }
    }

    private func updateStatusItemIcon(isPaused: Bool) {
        guard let button = statusItem?.button else { return }
        let assetName = isPaused ? "MenuBarIconPaused" : "MenuBarIcon"
        let fallbackSymbol = isPaused ? "pause.rectangle" : "doc.on.clipboard"
        let description = isPaused
            ? String(localized: "Pasto (Paused)")
            : String(localized: "Pasto")

        let image: NSImage?
        if let customImage = NSImage(named: NSImage.Name(assetName))?.copy() as? NSImage {
            customImage.size = NSSize(width: 18, height: 18)
            customImage.isTemplate = true
            customImage.accessibilityDescription = description
            image = customImage
        } else {
            let sfImage = NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: description)
                ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: description)
            sfImage?.isTemplate = true
            image = sfImage
        }

        button.image = image
        button.alphaValue = isPaused ? 0.72 : 1.0
    }

    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .rightMouseUp {
            showMenu()
        } else if SettingsManager.shared.menuBarClickOpensPopoverList {
            toggleMiniPopover()
        } else {
            togglePopover()
        }
    }

    // MARK: - Context Menu

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = SettingsManager.shared

        let showItem = NSMenuItem(
            title: String(localized: "Show Clipboard"),
            action: #selector(showClipboardAction),
            keyEquivalent: ""
        )
        let pasteStackItem = NSMenuItem(
            title: String(localized: "Open Paste Stack"),
            action: #selector(openPasteStackAction),
            keyEquivalent: ""
        )
        let newTextItem = NSMenuItem(
            title: String(localized: "New Text Item..."),
            action: #selector(newTextItemAction),
            keyEquivalent: ""
        )

        menu.addItem(showItem)
        menu.addItem(pasteStackItem)
        menu.addItem(newTextItem)
        menu.addItem(NSMenuItem.separator())

        let pauseItem = NSMenuItem(
            title: String(localized: "Pause Clipboard"),
            action: #selector(togglePauseAction),
            keyEquivalent: ""
        )
        pauseItem.state = clipboardMonitor.isPaused ? .on : .off

        let plainTextItem = NSMenuItem(
            title: String(localized: "Plain Text Mode"),
            action: #selector(togglePlainTextModeAction),
            keyEquivalent: ""
        )
        plainTextItem.state = settings.plainTextMode ? .on : .off

        let compactModeItem = NSMenuItem(
            title: String(localized: "Compact Mode"),
            action: #selector(toggleCompactModeAction),
            keyEquivalent: ""
        )
        compactModeItem.state = settings.compactMode ? .on : .off

        menu.addItem(pauseItem)
        menu.addItem(plainTextItem)
        menu.addItem(compactModeItem)
        menu.addItem(NSMenuItem.separator())

        let versionInfoItem = NSMenuItem(
            title: "Version \(UpdateManager.shared.currentVersionString)",
            action: nil,
            keyEquivalent: ""
        )
        versionInfoItem.isEnabled = false

        let settingsItem = NSMenuItem(
            title: String(localized: "Settings..."),
            action: #selector(showPreferencesAction),
            keyEquivalent: ","
        )

        let checkUpdatesItem = NSMenuItem(
            title: String(localized: "Check for Updates..."),
            action: #selector(checkForUpdatesAction),
            keyEquivalent: ""
        )

        let aboutItem = NSMenuItem(
            title: String(localized: "About Pasto"),
            action: #selector(showAboutAction),
            keyEquivalent: ""
        )
        let quitItem = NSMenuItem(
            title: String(localized: "Quit"),
            action: #selector(quitAction),
            keyEquivalent: "q"
        )

        menu.addItem(versionInfoItem)
        if let update = UpdateManager.shared.availableUpdate {
            let installUpdateItem = NSMenuItem(
                title: "Update to Pasto v\(update.version.raw)…",
                action: #selector(installAvailableUpdateAction),
                keyEquivalent: ""
            )
            installUpdateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            menu.addItem(installUpdateItem)
        }
        menu.addItem(checkUpdatesItem)
        menu.addItem(settingsItem)
        menu.addItem(aboutItem)
        menu.addItem(quitItem)

        for item in menu.items where !item.isSeparatorItem && item.action != nil {
            item.target = self
        }

        return menu
    }

    private func showMenu() {
        let menu = buildContextMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - Menu Actions

    @objc private func showClipboardAction() {
        showPanel()
    }

    @objc private func openPasteStackAction() {
        AppEventBus.shared.togglePasteStack()
    }

    @objc private func newTextItemAction() {
        showPanel()
        AppEventBus.shared.openNewTextItem()
    }

    @objc private func togglePauseAction() {
        clipboardMonitor.togglePause()
    }

    @objc private func togglePlainTextModeAction() {
        SettingsManager.shared.plainTextMode.toggle()
    }

    @objc private func toggleCompactModeAction() {
        SettingsManager.shared.compactMode.toggle()
    }

    @objc private func showPreferencesAction() {
        closeMiniPopover()
        QuickLookWindowController.shared.close()
        panel.hidePanelImmediately()
        PreferencesWindowController.shared.showPreferences()
    }

    @objc private func checkForUpdatesAction() {
        closeMiniPopover()
        QuickLookWindowController.shared.close()
        panel.hidePanelImmediately()
        UpdateWindowController.shared.showAndCheck(triggerCheck: true)
    }

    @objc private func installAvailableUpdateAction() {
        closeMiniPopover()
        QuickLookWindowController.shared.close()
        panel.hidePanelImmediately()
        UpdateWindowController.shared.showAndCheck(triggerCheck: false)
    }

    @objc private func showAboutAction() {
        closeMiniPopover()
        QuickLookWindowController.shared.close()
        panel.hidePanelImmediately()
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    // MARK: - Panel Lifecycle

    private func setupPanel() {
        let historyView = HistoryView(
            historyManager: historyManager,
            clipboardMonitor: clipboardMonitor,
            onDismiss: { [weak self] in
                self?.hidePanel()
            },
            onSettings: { [weak self] in
                self?.showPreferencesAction()
            },
            onResizeHeight: { [weak self] newHeight in
                self?.updateDrawerHeight(newHeight)
            },
            previousAppNameProvider: { [weak self] in
                self?.previousAppName
            },
            targetAppProvider: { [weak self] in
                self?.targetApplication
            },
            onPrepareForPaste: { [weak self] in
                self?.dismissPanelForPaste()
            }
        )

        panel = FloatingPanel(contentView: historyView)
    }

    private func setupEventMonitor() {
        eventMonitorManager = EventMonitorManager(panel: panel) { [weak self] in
            self?.hidePanel()
        }
    }

    func handleGlobalHotkey() {
        if panel.isVisible && SettingsManager.shared.cyclePinboardsOnRepeatShortcut {
            AppEventBus.shared.cycleNextPinboard()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        closeMiniPopover()
        historyManager.fetchItems()
        panel.showPanel()
        AppEventBus.shared.showHistoryPanel()
    }

    func hidePanel(restorePreviousApp: Bool = true) {
        panel.hidePanel(restorePreviousApp: restorePreviousApp)
    }

    @discardableResult
    func dismissPanelForPaste() -> NSRunningApplication? {
        QuickLookWindowController.shared.close()
        return panel.hidePanelForPaste()
    }

    @discardableResult
    func dismissMiniPopoverForPaste() -> NSRunningApplication? {
        let target = SourceAppHelper.shared.resolveTargetApplication(preferred: miniPopoverTargetApp)
        miniPopoverTargetApp = nil
        miniPopover?.performClose(nil)
        return target
    }

    func toggleMiniPopover() {
        if let popover = miniPopover, popover.isShown {
            closeMiniPopover()
            return
        }
        miniPopoverTargetApp = SourceAppHelper.shared.resolveTargetApplication()
        hidePanel()
        historyManager.fetchItems()

        let popover = miniPopover ?? {
            let p = NSPopover()
            p.behavior = .transient
            p.animates = true
            let content = MenuBarPopoverView(
                historyManager: historyManager,
                clipboardMonitor: clipboardMonitor,
                onDismiss: { [weak self] in self?.closeMiniPopover() },
                onOpenDrawer: { [weak self] in self?.showPanel() },
                onSettings: { [weak self] in self?.showPreferencesAction() },
                targetAppProvider: { [weak self] in
                    SourceAppHelper.shared.resolveTargetApplication(preferred: self?.miniPopoverTargetApp)
                },
                onPrepareForPaste: { [weak self] in
                    self?.dismissMiniPopoverForPaste()
                }
            )
            p.contentSize = NSSize(width: 340, height: 440)
            p.contentViewController = NSHostingController(rootView: content)
            self.miniPopover = p
            return p
        }()

        if let button = statusItem?.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func closeMiniPopover() {
        miniPopoverTargetApp = nil
        miniPopover?.performClose(nil)
    }

    deinit {
        eventMonitorManager = nil
        cancellables.removeAll()
    }
}

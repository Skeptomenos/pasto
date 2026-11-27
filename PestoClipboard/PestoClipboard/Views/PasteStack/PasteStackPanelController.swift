import AppKit
import Combine
import SwiftUI

// MARK: - Paste Stack Floating Panel

private final class PasteStackFloatingPanel: NSPanel {
    var onFrameChanged: ((NSRect) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        onFrameChanged?(frame)
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        onFrameChanged?(frameRect)
    }
}

// MARK: - Paste Stack Panel Controller

@MainActor
final class PasteStackPanelController {
    static let shared = PasteStackPanelController()

    private static let defaultSize = NSSize(width: 320, height: 400)
    private static let minSize = NSSize(width: 280, height: 280)
    private static let maxSize = NSSize(width: 480, height: 680)
    private static let edgeMargin: CGFloat = 20

    private static let originXKey = "PasteStackPanelOriginX"
    private static let originYKey = "PasteStackPanelOriginY"
    private static let widthKey = "PasteStackPanelWidth"
    private static let heightKey = "PasteStackPanelHeight"

    private var panel: PasteStackFloatingPanel?
    private var targetAppProvider: (() -> NSRunningApplication?)?
    private var lastExternalApp: NSRunningApplication?
    private var settingsCancellables = Set<AnyCancellable>()

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var stackWindow: NSPanel? {
        panel
    }

    private init() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastExternalApp = front
        }

        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier != Bundle.main.bundleIdentifier else {
                    return
                }
                self?.lastExternalApp = app
            }
            .store(in: &settingsCancellables)

        SettingsManager.shared.$showDuringScreenSharing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] allowSharing in
                self?.panel?.sharingType = allowSharing ? .readOnly : .none
            }
            .store(in: &settingsCancellables)
    }

    // MARK: - Public API

    func bind(targetAppProvider: @escaping () -> NSRunningApplication?) {
        self.targetAppProvider = targetAppProvider
    }

    func resolveTargetApp() -> NSRunningApplication? {
        if let provided = targetAppProvider?() {
            return provided
        }
        return lastExternalApp
    }

    func show() {
        let panel = ensurePanel()
        panel.sharingType = SettingsManager.shared.showDuringScreenSharing ? .readOnly : .none

        if !PasteStackManager.shared.isActive {
            PasteStackManager.shared.startStack()
        }

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        saveFrame(panel.frame)
        panel.orderOut(nil)
    }

    func toggle() {
        if isVisible {
            PasteStackManager.shared.stopStack()
            hide()
        } else {
            show()
        }
    }

    // MARK: - Panel Creation & Positioning

    private func ensurePanel() -> PasteStackFloatingPanel {
        if let existing = panel {
            return existing
        }

        let width = (UserDefaults.standard.object(forKey: Self.widthKey) as? CGFloat ?? Self.defaultSize.width)
            .clamped(to: Self.minSize.width...Self.maxSize.width)
        let height = (UserDefaults.standard.object(forKey: Self.heightKey) as? CGFloat ?? Self.defaultSize.height)
            .clamped(to: Self.minSize.height...Self.maxSize.height)

        let newPanel = PasteStackFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isMovableByWindowBackground = true
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false // SwiftUI draws the continuous 16pt glass shadow
        newPanel.minSize = Self.minSize
        newPanel.maxSize = Self.maxSize
        newPanel.isReleasedWhenClosed = false
        newPanel.sharingType = SettingsManager.shared.showDuringScreenSharing ? .readOnly : .none

        let rootView = PasteStackView(
            stackManager: PasteStackManager.shared,
            settings: SettingsManager.shared,
            targetAppProvider: { [weak self] in
                self?.resolveTargetApp()
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )
        .padding(8)

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting

        restoreOrPositionTopRight(newPanel)

        newPanel.onFrameChanged = { [weak self] frame in
            self?.saveFrame(frame)
        }

        self.panel = newPanel
        return newPanel
    }

    private func restoreOrPositionTopRight(_ panel: NSPanel) {
        if let savedX = UserDefaults.standard.object(forKey: Self.originXKey) as? CGFloat,
           let savedY = UserDefaults.standard.object(forKey: Self.originYKey) as? CGFloat {
            let candidate = NSRect(origin: NSPoint(x: savedX, y: savedY), size: panel.frame.size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(candidate) }) {
                panel.setFrameOrigin(candidate.origin)
                return
            }
        }

        positionTopRight(panel)
    }

    private func positionTopRight(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main else {
            panel.center()
            return
        }

        let visible = screen.visibleFrame
        let x = visible.maxX - panel.frame.width - Self.edgeMargin
        let y = visible.maxY - panel.frame.height - Self.edgeMargin
        panel.setFrameOrigin(NSPoint(x: max(visible.minX, x), y: max(visible.minY, y)))
    }

    private func saveFrame(_ frame: NSRect) {
        UserDefaults.standard.set(frame.origin.x, forKey: Self.originXKey)
        UserDefaults.standard.set(frame.origin.y, forKey: Self.originYKey)
        UserDefaults.standard.set(frame.width, forKey: Self.widthKey)
        UserDefaults.standard.set(frame.height, forKey: Self.heightKey)
    }
}

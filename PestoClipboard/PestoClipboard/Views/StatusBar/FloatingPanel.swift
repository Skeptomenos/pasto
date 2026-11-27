import AppKit
import Combine
import QuartzCore
import SwiftUI

// MARK: - Floating Panel (Paste Bottom Drawer)

class FloatingPanel: NSPanel {
    private static let slideOffset: CGFloat = 28
    private static let showAnimationDuration: TimeInterval = 0.18
    private static let hideAnimationDuration: TimeInterval = 0.12

    /// The app that was frontmost before we showed the panel
    private var previousApp: NSRunningApplication?

    /// Store the hosting view to use as first responder
    private var hostingView: NSView?

    /// Incremented on every show/hide so stale hide completions cannot order out a newly shown panel
    private var visibilityToken: Int = 0

    private var cancellables = Set<AnyCancellable>()

    // MARK: - Exposed Target App Properties

    var previousAppName: String? {
        targetApplication?.localizedName
    }

    var targetApplication: NSRunningApplication? {
        SourceAppHelper.shared.resolveTargetApplication(preferred: previousApp)
    }

    // MARK: - Initialization

    init<Content: View>(contentView: Content) {
        let initialScreenFrame = Self.activeScreen()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let initialRect = Self.dockedFrame(
            for: initialScreenFrame,
            desiredHeight: CGFloat(SettingsManager.shared.drawerHeight)
        )

        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        configurePanel()
        setupContent(contentView, size: initialRect.size)
        setupSettingsBindings()
    }

    private func configurePanel() {
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        minSize = NSSize(width: 320, height: Constants.minDrawerHeight)
        maxSize = NSSize(width: 10_000, height: Constants.maxDrawerHeight)
        syncSharingType()
    }

    private func setupContent<Content: View>(_ contentView: Content, size: NSSize) {
        let hosting = KeyAcceptingHostingView(rootView: contentView)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        self.contentView = hosting
        self.hostingView = hosting
    }

    private func setupSettingsBindings() {
        SettingsManager.shared.$showDuringScreenSharing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncSharingType()
            }
            .store(in: &cancellables)
    }

    private func syncSharingType() {
        sharingType = SettingsManager.shared.showDuringScreenSharing ? .readOnly : .none
    }

    override var initialFirstResponder: NSView? {
        get { hostingView }
        set {}
    }

    // MARK: - Show / Hide

    func showPanel() {
        if let resolved = SourceAppHelper.shared.resolveTargetApplication(preferred: nil) {
            previousApp = resolved
        }

        syncSharingType()
        visibilityToken += 1

        let targetFrame = currentDockedFrame()
        let startFrame = targetFrame.offsetBy(dx: 0, dy: -Self.slideOffset)

        setFrame(startFrame, display: false)
        alphaValue = 0
        makeKeyAndOrderFront(nil)

        if let hosting = hostingView {
            makeFirstResponder(hosting)
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.showAnimationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().setFrame(targetFrame, display: true)
            self.animator().alphaValue = 1
        }
    }

    func hidePanel(restorePreviousApp: Bool = true) {
        let appToActivate = restorePreviousApp ? targetApplication : nil
        previousApp = nil

        guard isVisible else {
            orderOut(nil)
            return
        }

        visibilityToken += 1
        let token = visibilityToken
        let hiddenFrame = frame.offsetBy(dx: 0, dy: -Self.slideOffset)

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.hideAnimationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().setFrame(hiddenFrame, display: true)
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.visibilityToken == token else { return }
                self.orderOut(nil)
                self.alphaValue = 1
                if restorePreviousApp,
                   !Self.hasOtherVisibleAppWindow(excluding: self) {
                    self.activateApp(appToActivate)
                }
            }
        })
    }

    /// Returns `true` when Pasto has another visible titled window (such as Settings, Edit,
    /// Rename, New Text Item, Onboarding, or About) so closing the drawer never hands focus
    /// back to the previous external app and buries Pasto's own window.
    static func hasOtherVisibleAppWindow(excluding excludedWindow: NSWindow?) -> Bool {
        NSApp.windows.contains { window in
            guard window !== excludedWindow,
                  window.isVisible,
                  window.alphaValue > 0,
                  !(window is NSPanel && window.styleMask.contains(.nonactivatingPanel)) else {
                return false
            }
            return window.styleMask.contains(.titled)
        }
    }

    /// Synchronously orders out the drawer panel (0ms) without re-activating any external app,
    /// used when transitioning immediately to Pasto's own Settings or About windows.
    func hidePanelImmediately() {
        previousApp = nil
        visibilityToken += 1
        orderOut(nil)
        alphaValue = 1
    }

    /// Synchronously orders out the drawer panel (0ms) so it immediately releases key-window focus
    /// before activating the target app and posting synthetic `⌘V`.
    @discardableResult
    func hidePanelForPaste() -> NSRunningApplication? {
        let appToActivate = targetApplication
        previousApp = nil
        visibilityToken += 1
        orderOut(nil)
        alphaValue = 1
        return appToActivate
    }

    private func activateApp(_ app: NSRunningApplication?) {
        guard let app else { return }
        PasteHelper.activateExternalApp(app)
    }

    // MARK: - Bottom Drawer Geometry & Resizing

    static func dockedFrame(for screenVisibleFrame: NSRect, desiredHeight: CGFloat) -> NSRect {
        let clampedHeight = desiredHeight.clamped(to: Constants.minDrawerHeight...Constants.maxDrawerHeight)
        let inset = Constants.drawerHorizontalInset
        let width = max(320, screenVisibleFrame.width - (inset * 2))
        return NSRect(
            x: screenVisibleFrame.minX + inset,
            y: screenVisibleFrame.minY + Constants.drawerBottomInset,
            width: width,
            height: clampedHeight
        )
    }

    static func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func currentDockedFrame(forHeight height: CGFloat? = nil) -> NSRect {
        let screenFrame = (Self.activeScreen() ?? screen)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let targetHeight = height ?? CGFloat(SettingsManager.shared.drawerHeight)
        return Self.dockedFrame(for: screenFrame, desiredHeight: targetHeight)
    }

    func updateDrawerHeight(_ newHeight: CGFloat) {
        let clamped = newHeight.clamped(to: Constants.minDrawerHeight...Constants.maxDrawerHeight)
        if abs(SettingsManager.shared.drawerHeight - Double(clamped)) > 0.01 {
            SettingsManager.shared.drawerHeight = Double(clamped)
        }

        let targetScreen = screen ?? Self.activeScreen()
        let screenVisibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let updatedFrame = Self.dockedFrame(for: screenVisibleFrame, desiredHeight: clamped)
        setFrame(updatedFrame, display: true, animate: false)
    }

    // MARK: - Overrides

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Key-accepting Hosting View

class KeyAcceptingHostingView<Content: View>: NSHostingView<Content> {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Workaround for a Swift optimizer crash (EarlyPerfInliner /
    // isCallerAndCalleeLayoutConstraintsCompatible) when inlining into this
    // generic NSHostingView subclass's implicit deinit under -O. Providing an
    // explicit deinit that opts out of optimization keeps the inliner off it.
    @_optimize(none)
    deinit {}
}

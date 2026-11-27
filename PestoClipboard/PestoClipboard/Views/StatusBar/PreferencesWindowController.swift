import AppKit
import SwiftUI

// MARK: - Preferences Window Controller

class PreferencesWindowController {
    static let shared = PreferencesWindowController()

    private var window: NSWindow?
    private var windowDelegate: PreferencesWindowDelegate?

    var preferencesWindow: NSWindow? {
        window
    }

    private init() {}

    func showPreferences() {
        if window == nil {
            createWindow()
        }
        guard let targetWindow = window else { return }
        NSApp.activate(ignoringOtherApps: true)
        targetWindow.orderFrontRegardless()
        targetWindow.makeKeyAndOrderFront(nil)

        // Reinforce key focus on the next runloop turn when invoked from an NSMenu inside a non-activating NSPanel.
        DispatchQueue.main.async { [weak self] in
            guard let activeWindow = self?.window, activeWindow.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            activeWindow.makeKeyAndOrderFront(nil)
        }
    }

    private func createWindow() {
        let preferencesView = PreferencesView()

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = String(localized: "Settings")
        newWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        newWindow.contentView = NSHostingView(rootView: preferencesView)
        newWindow.center()
        newWindow.isReleasedWhenClosed = false

        let delegate = PreferencesWindowDelegate { [weak self] in
            self?.window = nil
            self?.windowDelegate = nil
        }
        newWindow.delegate = delegate
        windowDelegate = delegate

        window = newWindow
    }
}

// MARK: - Preferences Window Delegate

private class PreferencesWindowDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        // Enforce history limit when settings window closes
        ClipboardHistoryManager.shared.enforceHistoryLimit()
        onClose()
    }
}

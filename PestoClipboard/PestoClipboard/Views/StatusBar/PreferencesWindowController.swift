import AppKit
import Foundation
import SwiftUI

// MARK: - Preferences Window Controller

class PreferencesWindowController {
    static let shared = PreferencesWindowController()

    private var window: NSWindow?
    private var windowDelegate: PreferencesWindowDelegate?
    private var resignObserver: NSObjectProtocol?
    private var closeKeyMonitor: Any?
    private var openProtectionUntil: TimeInterval = 0

    var preferencesWindow: NSWindow? {
        window
    }

    private init() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleApplicationDidResignActive()
            }
        }
    }

    func showPreferences() {
        if window == nil {
            createWindow()
        }
        guard let targetWindow = window else { return }

        // Guard against AppKit's NSMenu teardown on a .nonactivatingPanel handing focus back
        // to the previous foreground app during the first ~650ms after clicking "Settings...".
        openProtectionUntil = ProcessInfo.processInfo.systemUptime + 0.65
        targetWindow.level = .floating
        NSApp.activate()
        targetWindow.orderFrontRegardless()
        targetWindow.makeKeyAndOrderFront(nil)

        // Runs strictly AFTER NSMenu exits RunLoop.Mode.eventTracking
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                self?.reinforceForegroundFocus()
            }
        }

        // Second reinforcement after menu fade-out completes (~200ms)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.reinforceForegroundFocus()
        }
    }

    /// Drops the Settings window back to `.normal` level immediately before opening an external
    /// macOS window (such as `System Settings → Privacy & Security → Accessibility`) so System Settings
    /// appears cleanly in front.
    func yieldLevelForExternalSystemWindow() {
        openProtectionUntil = 0
        window?.level = .normal
    }

    private func reinforceForegroundFocus() {
        guard let activeWindow = window, activeWindow.isVisible else { return }
        activeWindow.level = .floating
        NSApp.activate()
        activeWindow.orderFrontRegardless()
        activeWindow.makeKeyAndOrderFront(nil)
    }

    private func handleApplicationDidResignActive() {
        guard let activeWindow = window, activeWindow.isVisible else { return }
        if ProcessInfo.processInfo.systemUptime < openProtectionUntil {
            // AppKit NSMenu teardown just tried to restore the previous app — reclaim focus!
            DispatchQueue.main.async { [weak self] in
                self?.reinforceForegroundFocus()
            }
        } else {
            // User intentionally switched to another app (e.g. System Settings or IDE) —
            // drop back to .normal level so other apps can sit cleanly in front of Settings.
            activeWindow.level = .normal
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
        newWindow.level = .floating
        newWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        newWindow.contentView = NSHostingView(rootView: preferencesView)
        newWindow.center()
        newWindow.isReleasedWhenClosed = false

        if closeKeyMonitor == nil {
            closeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let win = self?.window,
                      win.isVisible,
                      win.isKeyWindow,
                      event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "w" else {
                    return event
                }
                win.performClose(nil)
                return nil
            }
        }

        let delegate = PreferencesWindowDelegate { [weak self] in
            if let monitor = self?.closeKeyMonitor {
                NSEvent.removeMonitor(monitor)
                self?.closeKeyMonitor = nil
            }
            self?.openProtectionUntil = 0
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

import AppKit
import Combine
import Foundation
import SwiftUI

/// Dedicated macOS Accessibility permission guide window.
/// Note: Apple's `AXIsProcessTrustedWithOptions(prompt: true)` only shows the system dialog once per
/// app installation. Showing Pasto's own guided window with a direct deep link to
/// `System Settings → Privacy & Security → Accessibility` and live 0.6s status detection ensures
/// users are never left guessing why direct paste (`⌘V`) did not fire.
@MainActor
final class AccessibilityPermissionGuideController {
    static let shared = AccessibilityPermissionGuideController()

    private var window: NSWindow?
    private var windowDelegate: GuideWindowDelegate?
    private var closeKeyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var openProtectionUntil: TimeInterval = 0

    var guideWindow: NSWindow? {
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

    func showGuide(triggeredByPasteAttempt: Bool = false) {
        // Register Pasto in macOS's Accessibility list so the toggle is visible in System Settings
        if !PasteHelper.isRunningTests {
            AccessibilityHelper.requestPermission()
        }

        if window == nil {
            createWindow(triggeredByPasteAttempt: triggeredByPasteAttempt)
        } else if let hosting = window?.contentView as? NSHostingView<AccessibilityPermissionGuideView> {
            hosting.rootView = makeRootView(triggeredByPasteAttempt: triggeredByPasteAttempt)
        }

        guard let targetWindow = window else { return }
        openProtectionUntil = ProcessInfo.processInfo.systemUptime + 0.65
        targetWindow.level = .floating
        NSApp.activate()
        targetWindow.orderFrontRegardless()
        targetWindow.makeKeyAndOrderFront(nil)

        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                self?.reinforceFocus()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.reinforceFocus()
        }
    }

    func close() {
        window?.close()
    }

    func openSystemAccessibilitySettings() {
        // Drop to .normal before opening Apple's System Settings so System Settings appears in front
        openProtectionUntil = 0
        window?.level = .normal
        if !PasteHelper.isRunningTests {
            AccessibilityHelper.requestPermission()
            AccessibilityHelper.openAccessibilitySettings()
        }
    }

    private func reinforceFocus() {
        guard let activeWindow = window, activeWindow.isVisible, openProtectionUntil > 0 else { return }
        activeWindow.level = .floating
        NSApp.activate()
        activeWindow.orderFrontRegardless()
        activeWindow.makeKeyAndOrderFront(nil)
    }

    private func handleApplicationDidResignActive() {
        guard let activeWindow = window, activeWindow.isVisible else { return }
        if ProcessInfo.processInfo.systemUptime < openProtectionUntil {
            DispatchQueue.main.async { [weak self] in
                self?.reinforceFocus()
            }
        } else {
            activeWindow.level = .normal
        }
    }

    private func makeRootView(triggeredByPasteAttempt: Bool) -> AccessibilityPermissionGuideView {
        AccessibilityPermissionGuideView(
            triggeredByPasteAttempt: triggeredByPasteAttempt,
            onOpenSettings: { [weak self] in
                self?.openSystemAccessibilitySettings()
            },
            onRevealAppInFinder: {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            },
            onClose: { [weak self] in
                self?.close()
            }
        )
    }

    private func createWindow(triggeredByPasteAttempt: Bool) {
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = String(localized: "Enable Direct Paste — Pasto")
        newWindow.level = .floating
        newWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        newWindow.contentView = NSHostingView(rootView: makeRootView(triggeredByPasteAttempt: triggeredByPasteAttempt))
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

        let delegate = GuideWindowDelegate { [weak self] in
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

private final class GuideWindowDelegate: NSObject, NSWindowDelegate {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

// MARK: - Guide SwiftUI View

struct AccessibilityPermissionGuideView: View {
    let triggeredByPasteAttempt: Bool
    let onOpenSettings: () -> Void
    let onRevealAppInFinder: () -> Void
    let onClose: () -> Void

    @State private var isTrusted: Bool = AccessibilityHelper.hasPermission
    private let pollTimer = Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill((isTrusted ? Color.green : Color.orange).opacity(0.15))
                        .frame(width: 52, height: 52)
                    Image(systemName: isTrusted ? "checkmark.shield.fill" : "hand.raised.square.on.square.fill")
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(isTrusted ? .green : .orange)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(isTrusted ? "Direct Paste Is Ready!" : "Allow Pasto to Paste Directly")
                        .font(.system(size: 17, weight: .bold))

                    Text(
                        triggeredByPasteAttempt
                            ? "Your item was copied to the clipboard (press ⌘V now). Enable Accessibility once so double-clicking pastes automatically."
                            : "macOS requires Accessibility permission so Pasto can paste items directly into your active window."
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                stepRow(
                    number: "1",
                    title: "Open macOS Accessibility Settings",
                    detail: "Click \"Open Accessibility Settings\" below to jump straight to Privacy & Security → Accessibility."
                )
                stepRow(
                    number: "2",
                    title: "Switch \"Pasto\" ON",
                    detail: "Toggle Pasto ON in the app list (if it is already ON from an older version, toggle it OFF and back ON once)."
                )
                stepRow(
                    number: "3",
                    title: "Automatic Live Detection",
                    detail: "This window detects the change immediately — no restart required."
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
            )

            // Live permission status pill
            HStack(spacing: 8) {
                Image(systemName: isTrusted ? "checkmark.circle.fill" : "clock.arrow.2.circlepath")
                    .foregroundStyle(isTrusted ? .green : .orange)
                Text(
                    isTrusted
                        ? "Accessibility permission granted — double-click any card to paste!"
                        : "Waiting for Accessibility permission in macOS System Settings…"
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isTrusted ? .green : .secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background((isTrusted ? Color.green : Color.orange).opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Button("Reveal Pasto in Finder") {
                    onRevealAppInFinder()
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .help("Selects Pasto.app in Finder in case you want to drag it into Accessibility Settings")

                Spacer()

                Button(isTrusted ? "Done" : "Later", action: onClose)
                    .keyboardShortcut(.escape, modifiers: [])

                if !isTrusted {
                    Button {
                        onOpenSettings()
                    } label: {
                        Label("Open Accessibility Settings", systemImage: "arrow.up.forward.app.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [])
                }
            }
        }
        .padding(22)
        .frame(width: 500, height: 400)
        .onReceive(pollTimer) { _ in
            let current = AccessibilityHelper.hasPermission
            if current != isTrusted {
                isTrusted = current
            }
        }
    }

    private func stepRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color(hex: "#0A84FF") ?? .accentColor))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

import AppKit
import CoreGraphics
import Foundation

/// Helper for writing clipboard items to the pasteboard
/// Extracted for testability
struct PasteHelper {

    /// Writes a clipboard item to the given pasteboard
    /// - Parameters:
    ///   - item: The clipboard item to write
    ///   - pasteboard: The pasteboard to write to
    ///   - asPlainText: If true, strips all formatting and writes plain text only
    static func writeToClipboard(
        item: ClipboardItem,
        pasteboard: NSPasteboard,
        asPlainText: Bool
    ) {
        pasteboard.clearContents()

        switch item.itemType {
        case .text, .rtf:
            if asPlainText {
                // Strip formatting and paste as plain text only
                pasteboard.setString(item.textContent ?? "", forType: .string)
            } else {
                // Preserve HTML & RTF formatting if available
                if let htmlEntry = item.contents?.first(where: { $0.type == NSPasteboard.PasteboardType.html.rawValue }),
                   let htmlData = htmlEntry.value {
                    pasteboard.setData(htmlData, forType: .html)
                }
                if let rtfData = item.rtfData {
                    pasteboard.setData(rtfData, forType: .rtf)
                }
                // Always include plain text as fallback
                pasteboard.setString(item.textContent ?? "", forType: .string)
            }

        case .image:
            if !writeMultiFormatContents(item.contents, to: pasteboard) {
                // Fallback for legacy items without multi-format content
                if let imageData = item.imageData {
                    pasteboard.setData(imageData, forType: .png)
                }
            }

        case .file:
            if let urls = item.fileURLs {
                pasteboard.writeObjects(urls as [NSURL])
            }
        }

        // Add Pesto marker so ClipboardMonitor ignores this paste
        addPestoMarker(to: pasteboard)
    }

    /// Writes a single specific UTI representation from an item onto the pasteboard (with Pasto self-marker).
    @discardableResult
    static func writeSpecificFormat(
        uti: String,
        from item: ClipboardItem,
        to pasteboard: NSPasteboard
    ) -> Bool {
        guard let resolved = item.rawData(forUTI: uti) else { return false }
        pasteboard.clearContents()
        let pbType = NSPasteboard.PasteboardType(resolved.uti)
        if pbType == .string, let str = String(data: resolved.data, encoding: .utf8) {
            pasteboard.setString(str, forType: .string)
        } else {
            pasteboard.setData(resolved.data, forType: pbType)
        }
        addPestoMarker(to: pasteboard)
        return true
    }

    /// Replaces the pasteboard contents with plain text only, stripping all formatting.
    /// Used by plaintext mode to rewrite the live clipboard at capture time. Adds the Pesto
    /// marker so ClipboardMonitor ignores the resulting change (no capture loop).
    static func writePlainText(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        addPestoMarker(to: pasteboard)
    }

    /// Adds the Pesto source marker to the pasteboard
    /// This allows ClipboardMonitor to detect and ignore clipboard changes from Pesto itself
    private static func addPestoMarker(to pasteboard: NSPasteboard) {
        pasteboard.setData(Data(), forType: ClipboardMonitor.pestoPasteboardType)
    }

    /// Writes all stored content formats to the pasteboard, preserving original order.
    /// Uses declareTypes to ensure all formats are available to receiving apps.
    /// - Returns: true if contents were written, false if contents was nil or empty
    private static func writeMultiFormatContents(
        _ contents: Set<ClipboardItemContent>?,
        to pasteboard: NSPasteboard
    ) -> Bool {
        guard let contents = contents, !contents.isEmpty else { return false }

        // Sort by original order (preserves source app's preferred format order)
        let sortedContents = contents.sorted { $0.order < $1.order }

        // Declare all types first (including Pesto marker), then set data
        var types = sortedContents.compactMap { $0.value != nil ? $0.pasteboardType : nil }
        types.append(ClipboardMonitor.pestoPasteboardType)
        pasteboard.declareTypes(types, owner: nil)

        for content in sortedContents {
            if let data = content.value {
                pasteboard.setData(data, forType: content.pasteboardType)
            }
        }

        return true
    }

    /// Checks if a pasteboard contains RTF data
    static func pasteboardHasRTF(_ pasteboard: NSPasteboard) -> Bool {
        return pasteboard.data(forType: .rtf) != nil
    }

    /// Checks if a pasteboard contains only plain text (no RTF)
    static func pasteboardHasOnlyPlainText(_ pasteboard: NSPasteboard) -> Bool {
        return pasteboard.string(forType: .string) != nil && pasteboard.data(forType: .rtf) == nil
    }

    static var isRunningTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || env["XCTestSessionIdentifier"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static func activateExternalApp(_ app: NSRunningApplication) {
        guard !app.isTerminated, !SourceAppHelper.isCurrentProcess(app) else { return }
        if let currentApp = NSApp, currentApp.isActive {
            currentApp.yieldActivation(to: app)
        }
        app.activate(options: .activateIgnoringOtherApps)
    }

    static func postCommandVKeystroke() {
        guard !isRunningTests else { return }
        let cmdFlag = CGEventFlags(rawValue: UInt64(CGEventFlags.maskCommand.rawValue) | 0x000008)
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: Constants.vKeyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: Constants.vKeyCode, keyDown: false)
        keyDown?.flags = cmdFlag
        keyUp?.flags = cmdFlag
        keyDown?.post(tap: .cgSessionEventTap)
        keyUp?.post(tap: .cgSessionEventTap)
    }

    static func activateAndSimulatePaste(
        targetApp: NSRunningApplication?,
        delay: TimeInterval = Constants.pasteSimulationDelay,
        hasPermission: () -> Bool = { AccessibilityHelper.hasPermission },
        requestPermission: () -> Void = {
            guard !isRunningTests else { return }
            if let guideHandler = AccessibilityHelper.onPermissionMissingForPaste {
                guideHandler()
            } else {
                AccessibilityHelper.requestPermission()
                AccessibilityHelper.openAccessibilitySettings()
            }
        },
        activateApp: @escaping (NSRunningApplication) -> Void = { app in
            guard !isRunningTests else { return }
            activateExternalApp(app)
        },
        postKeystroke: @escaping () -> Void = {
            postCommandVKeystroke()
        }
    ) {
        if let targetApp, !targetApp.isTerminated {
            activateApp(targetApp)
        }

        guard hasPermission() else {
            requestPermission()
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            waitForActivationAndPost(
                targetApp: targetApp,
                remainingRetries: 4,
                didRetry: false,
                activateApp: activateApp,
                postKeystroke: postKeystroke
            )
        }
    }

    private static func waitForActivationAndPost(
        targetApp: NSRunningApplication?,
        remainingRetries: Int,
        didRetry: Bool,
        activateApp: @escaping (NSRunningApplication) -> Void,
        postKeystroke: @escaping () -> Void
    ) {
        if !isRunningTests,
           let targetApp,
           !targetApp.isTerminated,
           !SourceAppHelper.isCurrentProcess(targetApp),
           !targetApp.isActive,
           remainingRetries > 0 {
            activateApp(targetApp)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
                waitForActivationAndPost(
                    targetApp: targetApp,
                    remainingRetries: remainingRetries - 1,
                    didRetry: true,
                    activateApp: activateApp,
                    postKeystroke: postKeystroke
                )
            }
            return
        }

        if didRetry && !isRunningTests {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
                postKeystroke()
            }
        } else {
            postKeystroke()
        }
    }
}

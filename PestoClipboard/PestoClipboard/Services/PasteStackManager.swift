import AppKit
import Combine
import Foundation

public enum PasteStackJoinSeparator: String, CaseIterable, Identifiable, Sendable {
    case newline = "newline"
    case comma = "comma"
    case tab = "tab"
    case space = "space"
    case markdownList = "bullets"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .newline: return String(localized: "Newlines")
        case .comma: return String(localized: "Comma-Separated (, )")
        case .tab: return String(localized: "Tab-Separated (Sheets)")
        case .space: return String(localized: "Spaces")
        case .markdownList: return String(localized: "Markdown Bullet List")
        }
    }

    public func join(_ parts: [String]) -> String {
        switch self {
        case .newline:
            return parts.joined(separator: "\n")
        case .comma:
            return parts.joined(separator: ", ")
        case .tab:
            return parts.joined(separator: "\t")
        case .space:
            return parts.joined(separator: " ")
        case .markdownList:
            return parts.map { "- \($0)" }.joined(separator: "\n")
        }
    }
}

/// Sequential Paste Stack engine (`⇧⌘C`), modeled after Paste's Paste Stack workflow.
/// When active, copied items queue up in order and can be pasted one-by-one or all at once.
@MainActor
final class PasteStackManager: ObservableObject {
    static let shared = PasteStackManager()

    @Published var isActive: Bool = false
    @Published private(set) var items: [ClipboardItem] = []
    @Published private(set) var canUndo: Bool = false

    private var undoBuffer: (item: ClipboardItem, index: Int)?

    init() {}

    // MARK: - Stack Lifecycle

    func startStack(with initialItems: [ClipboardItem] = []) {
        isActive = true
        for item in initialItems where !contains(item) {
            items.append(item)
        }
    }

    func stopStack() {
        isActive = false
    }

    func toggleStack() {
        isActive.toggle()
    }

    // MARK: - Queue Operations

    func contains(_ item: ClipboardItem) -> Bool {
        items.contains { $0.id == item.id }
    }

    func enqueue(_ item: ClipboardItem) {
        if let existingIndex = items.firstIndex(where: { $0.id == item.id }) {
            items.remove(at: existingIndex)
        }
        items.append(item)
    }

    @discardableResult
    func popNext() -> ClipboardItem? {
        guard !items.isEmpty else { return nil }
        let next = items.removeFirst()
        undoBuffer = (next, 0)
        canUndo = true
        return next
    }

    func removeItem(_ item: ClipboardItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = items.remove(at: idx)
        undoBuffer = (removed, idx)
        canUndo = true
    }

    func remove(at offsets: IndexSet) {
        if let first = offsets.first, first < items.count {
            undoBuffer = (items[first], first)
            canUndo = true
        }
        for index in offsets.sorted(by: >) where index < items.count {
            items.remove(at: index)
        }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var copy = items
        let moving = source.map { copy[$0] }
        for index in source.sorted(by: >) {
            copy.remove(at: index)
        }
        let adjustedDestination = destination - source.filter { $0 < destination }.count
        let clamped = max(0, min(adjustedDestination, copy.count))
        copy.insert(contentsOf: moving, at: clamped)
        items = copy
    }

    func moveItem(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              items.indices.contains(sourceIndex),
              (0..<items.count).contains(destinationIndex) else { return }
        let item = items.remove(at: sourceIndex)
        items.insert(item, at: destinationIndex)
    }

    func reverseOrder() {
        items.reverse()
    }

    func undo() {
        guard let buffered = undoBuffer, !buffered.item.isDeleted else {
            undoBuffer = nil
            canUndo = false
            return
        }
        let insertIndex = min(buffered.index, items.count)
        if !contains(buffered.item) {
            items.insert(buffered.item, at: insertIndex)
        }
        undoBuffer = nil
        canUndo = false
    }

    func clear() {
        items.removeAll()
        undoBuffer = nil
        canUndo = false
    }

    func pruneDeletedItems() {
        items.removeAll { $0.isDeleted || $0.managedObjectContext == nil }
    }

    // MARK: - Pasting Actions

    func pasteNext(asPlainText: Bool, targetApp: NSRunningApplication? = nil) {
        guard let next = popNext() else { return }
        performPaste(item: next, asPlainText: asPlainText, targetApp: targetApp)
    }

    func pasteOutOfTurn(_ item: ClipboardItem, asPlainText: Bool, targetApp: NSRunningApplication? = nil) {
        removeItem(item)
        performPaste(item: item, asPlainText: asPlainText, targetApp: targetApp)
    }

    func pasteAll(asPlainText: Bool, separator: String = "\n", targetApp: NSRunningApplication? = nil) {
        guard !items.isEmpty else { return }
        let textParts = items.map { $0.displayText }
        let joined = textParts.joined(separator: separator)
        items.removeAll()
        undoBuffer = nil
        canUndo = false

        PasteHelper.writePlainText(joined, to: NSPasteboard.general)
        activateAndSimulatePaste(targetApp: targetApp)
    }

    @discardableResult
    func pasteAllJoined(
        mode: PasteStackJoinSeparator,
        asPlainText: Bool,
        simulateKeystroke: Bool = true,
        targetApp: NSRunningApplication? = nil
    ) -> String? {
        guard !items.isEmpty else { return nil }
        let joined = mode.join(items.map(\.displayText))
        items.removeAll()
        undoBuffer = nil
        canUndo = false

        PasteHelper.writePlainText(joined, to: NSPasteboard.general)
        if simulateKeystroke {
            activateAndSimulatePaste(targetApp: targetApp)
        }
        return joined
    }

    private func performPaste(item: ClipboardItem, asPlainText: Bool, targetApp: NSRunningApplication?) {
        PasteHelper.writeToClipboard(item: item, pasteboard: NSPasteboard.general, asPlainText: asPlainText)
        activateAndSimulatePaste(targetApp: targetApp)
    }

    private func activateAndSimulatePaste(targetApp: NSRunningApplication?) {
        if let targetApp {
            targetApp.activate(options: .activateIgnoringOtherApps)
        }
        guard AccessibilityHelper.hasPermission else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.pasteSimulationDelay) {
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
    }
}

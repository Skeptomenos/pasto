import AppKit
import SwiftUI

// MARK: - Paste Keyboard Handlers Extension

extension View {
    func historyKeyboardHandlers(
        viewModel: HistoryViewModel,
        focusedField: FocusState<HistoryView.FocusField?>.Binding,
        isSearchFocused: Bool,
        onDismiss: @escaping () -> Void,
        onSettings: @escaping () -> Void = {}
    ) -> some View {
        func deferred(_ action: @escaping () -> Void) {
            DispatchQueue.main.async(execute: action)
        }

        func isAnotherModalKey() -> Bool {
            guard let keyWindow = NSApp?.keyWindow else { return false }
            return !(keyWindow is FloatingPanel)
        }

        return self
            // Horizontal carousel navigation & Cmd+Arrow pinboard switching
            .onKeyPress(keys: [.leftArrow]) { press in
                guard !isAnotherModalKey() else { return .ignored }
                if press.modifiers.contains(.command) {
                    deferred { viewModel.selectPreviousPinboard() }
                    return .handled
                }
                guard !isSearchFocused else { return .ignored }
                deferred {
                    focusedField.wrappedValue = .list
                    viewModel.moveSelection(by: -1)
                }
                return .handled
            }
            .onKeyPress(keys: [.rightArrow]) { press in
                guard !isAnotherModalKey() else { return .ignored }
                if press.modifiers.contains(.command) {
                    deferred { viewModel.selectNextPinboard() }
                    return .handled
                }
                guard !isSearchFocused else { return .ignored }
                deferred {
                    focusedField.wrappedValue = .list
                    viewModel.moveSelection(by: 1)
                }
                return .handled
            }
            // Up/Down jumps cleanly between Power Search and the Card Carousel
            .onKeyPress(.upArrow) {
                guard !isAnotherModalKey() else { return .ignored }
                deferred {
                    if !viewModel.isSearchActive {
                        viewModel.activateSearch()
                        AppEventBus.shared.focusSearch()
                    }
                }
                return .handled
            }
            .onKeyPress(.downArrow) {
                guard !isAnotherModalKey() else { return .ignored }
                deferred {
                    if isSearchFocused {
                        viewModel.isSearchActive = false
                        focusedField.wrappedValue = .list
                        if viewModel.selectedIndex < 0 {
                            viewModel.selectedIndex = 0
                        }
                    } else {
                        viewModel.moveSelection(by: 1)
                    }
                }
                return .handled
            }
            // Tab / Shift+Tab cycles Pinboards
            .onKeyPress(keys: [.tab]) { press in
                guard !isAnotherModalKey(), !isSearchFocused else { return .ignored }
                deferred {
                    if press.modifiers.contains(.shift) {
                        viewModel.selectPreviousPinboard()
                    } else {
                        viewModel.selectNextPinboard()
                    }
                }
                return .handled
            }
            // Return activates selected item (Shift+Return forces Plain Text)
            .onKeyPress(keys: [.return]) { press in
                guard !isAnotherModalKey() else { return .ignored }
                let plain = press.modifiers.contains(.shift) || viewModel.settings.plainTextMode
                deferred {
                    viewModel.activateSelectedItem(
                        asPlainText: plain,
                        onDismiss: onDismiss
                    )
                }
                return .handled
            }
            // Space toggles Quick Look rich preview
            .onKeyPress(.space) {
                guard !isAnotherModalKey(), !isSearchFocused else { return .ignored }
                deferred { viewModel.toggleQuickLookForSelected() }
                return .handled
            }
            // Delete / Forward Delete
            .onKeyPress(.delete) {
                guard !isAnotherModalKey(), !isSearchFocused else { return .ignored }
                deferred { viewModel.deleteSelectedItem() }
                return .handled
            }
            .onKeyPress(.deleteForward) {
                guard !isAnotherModalKey(), !isSearchFocused else { return .ignored }
                deferred { viewModel.deleteSelectedItem() }
                return .handled
            }
            // Layered Escape: Quick Look -> Power Search -> Dismiss Drawer
            .onKeyPress(.escape) {
                guard !isAnotherModalKey() else { return .ignored }
                deferred {
                    if viewModel.itemToPreview != nil {
                        viewModel.itemToPreview = nil
                    } else if viewModel.isSearchActive || !viewModel.searchText.isEmpty {
                        viewModel.deactivateSearchAndClear()
                        focusedField.wrappedValue = .list
                    } else {
                        onDismiss()
                    }
                }
                return .handled
            }
            // Cmd+[ and Cmd+] switch Pinboards
            .onKeyPress(keys: ["[", "]"]) { press in
                guard !isAnotherModalKey(), press.modifiers.contains(.command) else { return .ignored }
                let ch = press.characters
                deferred {
                    if ch == "[" {
                        viewModel.selectPreviousPinboard()
                    } else {
                        viewModel.selectNextPinboard()
                    }
                }
                return .handled
            }
            // Cmd+F or '/' activates Power Search
            .onKeyPress(keys: ["f", "/"]) { press in
                guard !isAnotherModalKey() else { return .ignored }
                let ch = press.characters.lowercased()
                if ch == "f" {
                    guard press.modifiers.contains(.command) else {
                        return handleTypeToSearch(press: press, viewModel: viewModel, isSearchFocused: isSearchFocused)
                    }
                } else if isSearchFocused {
                    return .ignored
                }
                deferred {
                    viewModel.activateSearch()
                    AppEventBus.shared.focusSearch()
                }
                return .handled
            }
            // Cmd+C (Copy without pasting / Cmd+Shift+C Add to Paste Stack)
            .onKeyPress(keys: ["c"]) { press in
                guard !isAnotherModalKey() else { return .ignored }
                if press.modifiers.contains(.command) {
                    if press.modifiers.contains(.shift) {
                        deferred {
                            if let selected = viewModel.selectedItem {
                                viewModel.addToPasteStack(selected)
                            } else {
                                AppEventBus.shared.togglePasteStack()
                            }
                        }
                        return .handled
                    }
                    guard !isSearchFocused else { return .ignored }
                    deferred {
                        if let selected = viewModel.selectedItem {
                            viewModel.copyToClipboard(selected)
                        }
                    }
                    return .handled
                }
                return handleTypeToSearch(press: press, viewModel: viewModel, isSearchFocused: isSearchFocused)
            }
            // Cmd+E Edit, Cmd+R Rename, Cmd+N New Item, Cmd+P Pin, Cmd+, Settings
            .onKeyPress(keys: ["e", "r", "n", "p", ","]) { press in
                guard !isAnotherModalKey() else { return .ignored }
                if press.modifiers.contains(.command) {
                    let ch = press.characters.lowercased()
                    deferred {
                        switch ch {
                        case "e":
                            viewModel.triggerEditForSelected()
                        case "r":
                            viewModel.triggerRenameForSelected()
                        case "n":
                            viewModel.isCreatingNewItem = true
                        case "p":
                            if let selected = viewModel.selectedItem {
                                if let firstBoard = viewModel.selectedPinboard ?? viewModel.pinboards.first {
                                    viewModel.historyManager.toggleItem(selected, in: firstBoard)
                                } else {
                                    viewModel.presentCreatePinboard(with: selected)
                                }
                            }
                        case ",":
                            onSettings()
                        default:
                            break
                        }
                    }
                    return .handled
                }
                return handleTypeToSearch(press: press, viewModel: viewModel, isSearchFocused: isSearchFocused)
            }
            // Cmd+1..9 (anywhere) & 1..9 (when carousel focused) Quick Paste
            .onKeyPress(keys: ["1", "2", "3", "4", "5", "6", "7", "8", "9"]) { press in
                guard !isAnotherModalKey() else { return .ignored }
                let hasCmd = press.modifiers.contains(.command)
                guard hasCmd || !isSearchFocused else { return .ignored }
                let characters = press.characters
                let plain = press.modifiers.contains(.shift) || viewModel.settings.plainTextMode
                deferred {
                    if let number = Int(String(characters)), number >= 1, number <= 9 {
                        viewModel.pasteItemAtIndex(
                            number - 1,
                            asPlainText: plain,
                            onDismiss: onDismiss
                        )
                    }
                }
                return .handled
            }
            // Instant Paste-style Type-to-Search for any remaining printable letters
            .onKeyPress(phases: .down) { press in
                guard !isAnotherModalKey() else { return .ignored }
                return handleTypeToSearch(press: press, viewModel: viewModel, isSearchFocused: isSearchFocused)
            }
    }

    private func handleTypeToSearch(
        press: KeyPress,
        viewModel: HistoryViewModel,
        isSearchFocused: Bool
    ) -> KeyPress.Result {
        guard !isSearchFocused else { return .ignored }
        if let keyWindow = NSApp?.keyWindow, keyWindow.firstResponder is NSTextView {
            return .ignored
        }
        let disallowedModifiers: EventModifiers = [.command, .control, .option]
        guard press.modifiers.intersection(disallowedModifiers).isEmpty else { return .ignored }

        let chars = press.characters
        guard chars.count == 1,
              let scalar = chars.unicodeScalars.first,
              CharacterSet.letters.contains(scalar) else {
            return .ignored
        }

        DispatchQueue.main.async {
            viewModel.searchText = chars
            viewModel.activateSearch()
            AppEventBus.shared.focusSearch()
        }
        return .handled
    }
}

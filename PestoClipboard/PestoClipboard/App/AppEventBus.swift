import Combine
import Foundation

// MARK: - App Events

enum AppEvent: Equatable {
    case showHistoryPanel
    case hideHistoryPanel
    case openHistoryPanel
    case deleteSelectedItem
    case toggleQuickLook
    case openNewTextItem
    case renameSelectedItem
    case editSelectedItem
    case togglePasteStack
    case cycleNextPinboard
    case cyclePreviousPinboard
    case focusSearch
}

// MARK: - App Event Bus

final class AppEventBus {
    static let shared = AppEventBus()

    private let subject = PassthroughSubject<AppEvent, Never>()

    var publisher: AnyPublisher<AppEvent, Never> {
        subject.eraseToAnyPublisher()
    }

    private init() {}

    func send(_ event: AppEvent) {
        subject.send(event)
    }

    func publisher(for event: AppEvent) -> AnyPublisher<Void, Never> {
        subject
            .filter { $0 == event }
            .map { _ in () }
            .eraseToAnyPublisher()
    }
}

// MARK: - Convenience Extensions

extension AppEventBus {
    func showHistoryPanel() {
        send(.showHistoryPanel)
    }

    func hideHistoryPanel() {
        send(.hideHistoryPanel)
    }

    func openHistoryPanel() {
        send(.openHistoryPanel)
    }

    func deleteSelectedItem() {
        send(.deleteSelectedItem)
    }

    func toggleQuickLook() {
        send(.toggleQuickLook)
    }

    func openNewTextItem() {
        send(.openNewTextItem)
    }

    func renameSelectedItem() {
        send(.renameSelectedItem)
    }

    func editSelectedItem() {
        send(.editSelectedItem)
    }

    func togglePasteStack() {
        send(.togglePasteStack)
    }

    func cycleNextPinboard() {
        send(.cycleNextPinboard)
    }

    func cyclePreviousPinboard() {
        send(.cyclePreviousPinboard)
    }

    func focusSearch() {
        send(.focusSearch)
    }
}

import AppKit
import SwiftUI

struct HistoryListView: View {
    @ObservedObject var viewModel: HistoryViewModel
    let isSearchFocused: Bool
    let onDismiss: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(viewModel.filteredDecorators.enumerated()), id: \.element.id) { index, decorator in
                    HistoryItemRow(
                        decorator: decorator,
                        index: index + 1,
                        isSelected: index == viewModel.selectedIndex && !isSearchFocused,
                        onToggleStar: {
                            if let currentBoard = decorator.primaryPinboard {
                                viewModel.historyManager.removeItem(decorator.item, from: currentBoard)
                            } else if let targetBoard = viewModel.selectedPinboard ?? viewModel.pinboards.first {
                                viewModel.historyManager.addItem(decorator.item, to: targetBoard)
                            } else {
                                onDismiss()
                                ItemModalsController.shared.showCreatePinboardWindow(
                                    historyManager: viewModel.historyManager,
                                    initialItem: decorator.item
                                )
                            }
                        }
                    )
                    .id(decorator.id)
                    .tag(decorator.id)
                    .background {
                        CardMouseClickBridge(leadingExclusionWidth: 30) { forcePlainText, clickCount, timestamp in
                            viewModel.handleCardClick(
                                at: index,
                                now: timestamp,
                                eventClickCount: clickCount,
                                asPlainText: forcePlainText ? true : nil,
                                onDismiss: onDismiss
                            )
                        }
                    }
                    .onAppear {
                        decorator.isVisible = true
                        decorator.ensureThumbnailImage()
                    }
                    .onDisappear {
                        decorator.isVisible = false
                        // Delay cleanup to avoid thrashing during fast scrolling
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            if !decorator.isVisible {
                                decorator.cleanupImages()
                            }
                        }
                    }
                    .contextMenu {
                        CardContextMenu(
                            item: decorator.item,
                            index: index,
                            viewModel: viewModel,
                            onDismiss: onDismiss
                        )
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .padding(.top, 4)
            .onAppear {
                viewModel.selectedIndex = 0
                scrollToFirst(proxy: proxy)
            }
            .onChange(of: viewModel.filteredDecorators) { _, newDecorators in
                if !viewModel.suppressScrollToTop, let first = newDecorators.first {
                    proxy.scrollTo(first.id, anchor: .top)
                }
                viewModel.suppressScrollToTop = false
                viewModel.adjustSelectionAfterItemsChange()
            }
            .onChange(of: viewModel.selectionScrollTrigger) { _, _ in
                scrollToSelected(index: viewModel.selectedIndex, proxy: proxy)
            }
        }
    }

    private func scrollToFirst(proxy: ScrollViewProxy) {
        if let first = viewModel.filteredDecorators.first {
            proxy.scrollTo(first.id, anchor: .top)
        }
    }

    private func scrollToSelected(index: Int, proxy: ScrollViewProxy) {
        if index >= 0 && index < viewModel.filteredDecorators.count {
            withAnimation {
                proxy.scrollTo(viewModel.filteredDecorators[index].id, anchor: .center)
            }
        }
    }
}

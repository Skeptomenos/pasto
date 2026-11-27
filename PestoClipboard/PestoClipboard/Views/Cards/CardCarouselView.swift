import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared In-App Drag Session

/// Tracks the exact `ClipboardItem` currently being dragged from the card carousel so
/// Pinboard tabs in `TopBarView` can accept drops of ANY item type (images, files, rich text,
/// links, colors) while external apps receive clean native `NSItemProvider` payloads.
enum PasteDragSession {
    @MainActor
    static weak var draggedItem: ClipboardItem?

    @MainActor
    static func makeItemProvider(for decorator: ClipboardItemDecorator) -> NSItemProvider {
        draggedItem = decorator.item

        switch decorator.itemType {
        case .text:
            if let text = decorator.textContent {
                return NSItemProvider(object: text as NSString)
            }

        case .rtf:
            let provider = NSItemProvider()
            if let rtfData = decorator.item.rtfData {
                provider.registerDataRepresentation(
                    forTypeIdentifier: UTType.rtf.identifier,
                    visibility: .all
                ) { completion in
                    completion(rtfData, nil)
                    return nil
                }
            }
            if let text = decorator.textContent {
                provider.registerObject(text as NSString, visibility: .all)
            }
            return provider

        case .image:
            if let imageData = decorator.fullImageData, let nsImage = NSImage(data: imageData) {
                return NSItemProvider(object: nsImage)
            }
            if let thumbnail = decorator.thumbnailImage {
                return NSItemProvider(object: thumbnail)
            }

        case .file:
            if let urls = decorator.fileURLs, !urls.isEmpty {
                if urls.count == 1 {
                    return NSItemProvider(object: urls[0] as NSURL)
                }
                let provider = NSItemProvider(object: urls[0] as NSURL)
                let joinedPaths = urls.map(\.path).joined(separator: "\n")
                provider.registerDataRepresentation(
                    forTypeIdentifier: UTType.utf8PlainText.identifier,
                    visibility: .all
                ) { completion in
                    completion(Data(joinedPaths.utf8), nil)
                    return nil
                }
                // Also populate system drag pasteboard with all file URLs for Finder multi-file drops
                let dragPB = NSPasteboard(name: .drag)
                dragPB.clearContents()
                dragPB.writeObjects(urls as [NSURL])
                return provider
            }
        }

        return NSItemProvider()
    }
}

// MARK: - Horizontal Card Carousel

struct CardCarouselView: View {
    @ObservedObject var viewModel: HistoryViewModel
    let isCompact: Bool
    let onDismiss: () -> Void

    @State private var isPinboardDropTargeted = false

    var body: some View {
        let decorators = viewModel.filteredDecorators

        Group {
            if decorators.isEmpty {
                PasteCarouselEmptyState(viewModel: viewModel)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: isCompact ? 10 : 14) {
                            ForEach(Array(decorators.enumerated()), id: \.element.id) { index, decorator in
                                PasteCardView(
                                    decorator: decorator,
                                    index: index + 1,
                                    isSelected: index == viewModel.selectedIndex,
                                    isCompact: isCompact,
                                    searchQuery: viewModel.searchText,
                                    onSelect: {
                                        viewModel.selectCard(at: index)
                                    },
                                    onActivate: {
                                        viewModel.handleCardDoubleClick(at: index, onDismiss: onDismiss)
                                    },
                                    onCardClick: { forcePlainText, clickCount, timestamp in
                                        viewModel.handleCardClick(
                                            at: index,
                                            now: timestamp,
                                            eventClickCount: clickCount,
                                            asPlainText: forcePlainText ? true : nil,
                                            onDismiss: onDismiss
                                        )
                                    },
                                    dragItemProvider: {
                                        PasteDragSession.makeItemProvider(for: decorator)
                                    }
                                )
                                .id(decorator.id)
                                .onAppear {
                                    decorator.isVisible = true
                                    decorator.ensureThumbnailImage()
                                }
                                .onDisappear {
                                    decorator.isVisible = false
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
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                        .padding(.bottom, 14)
                    }
                    .background(HorizontalScrollWheelBridge())
                    .onAppear {
                        scrollToSelectedOrLeading(proxy: proxy, animated: false)
                    }
                    .onChange(of: viewModel.selectionScrollTrigger) { _, _ in
                        scrollToSelected(index: viewModel.selectedIndex, proxy: proxy)
                    }
                    .onChange(of: viewModel.filteredDecorators) { oldDecorators, newDecorators in
                        if !viewModel.suppressScrollToTop,
                           let first = newDecorators.first,
                           first.id != oldDecorators.first?.id {
                            withAnimation(.easeOut(duration: 0.18)) {
                                proxy.scrollTo(first.id, anchor: .leading)
                            }
                        }
                        viewModel.suppressScrollToTop = false
                        viewModel.adjustSelectionAfterItemsChange()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isPinboardDropTargeted, let board = viewModel.selectedPinboard {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(board.swiftUIColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: [.item, .fileURL, .image, .url, .plainText, .utf8PlainText],
            isTargeted: $isPinboardDropTargeted
        ) { providers in
            guard let board = viewModel.selectedPinboard else { return false }
            return handlePinboardDropProviders(providers, onto: board, historyManager: viewModel.historyManager)
        }
    }

    private func scrollToSelectedOrLeading(proxy: ScrollViewProxy, animated: Bool) {
        let decorators = viewModel.filteredDecorators
        guard !decorators.isEmpty else { return }
        let targetIndex = (viewModel.selectedIndex >= 0 && viewModel.selectedIndex < decorators.count)
            ? viewModel.selectedIndex
            : 0
        let targetID = decorators[targetIndex].id
        if animated {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(targetID, anchor: .center)
            }
        } else {
            proxy.scrollTo(targetID, anchor: .leading)
        }
    }

    private func scrollToSelected(index: Int, proxy: ScrollViewProxy) {
        let decorators = viewModel.filteredDecorators
        guard index >= 0, index < decorators.count else { return }
        let anchor: UnitPoint = (index == 0) ? .leading : .center
        withAnimation(.easeOut(duration: 0.18)) {
            proxy.scrollTo(decorators[index].id, anchor: anchor)
        }
    }
}

// MARK: - Empty States

struct PasteCarouselEmptyState: View {
    @ObservedObject var viewModel: HistoryViewModel

    var body: some View {
        VStack(spacing: 10) {
            if viewModel.hasActiveFilters {
                emptySearchState
            } else if let board = viewModel.selectedPinboard {
                emptyPinboardState(board: board)
            } else {
                emptyClipboardState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    private var emptySearchState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary.opacity(0.75))

            Text("No Matching Items")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Text("Try a different search query or remove one of your active filters.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                viewModel.clearAllFilters()
            } label: {
                Text("Clear Filters")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 2)
        }
    }

    private func emptyPinboardState(board: Pinboard) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(board.swiftUIColor.opacity(0.16))
                    .frame(width: 48, height: 48)

                Image(systemName: "pin")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(board.swiftUIColor)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(board.swiftUIColor)
                    .frame(width: 8, height: 8)
                Text("No Items in \(board.name)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            Text("Drag any card onto this pinboard or right-click a card and choose Pin.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var emptyClipboardState: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary.opacity(0.75))

            Text("Clipboard is Empty")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Text("Copy text, links, images, colors, or files and they will appear here.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: - Vertical Mouse Wheel -> Horizontal Scroll Translator

/// Translates vertical scroll-wheel ticks (and vertical trackpad scrolls when hovering the
/// horizontal carousel) into smooth horizontal scrolling on the underlying `NSScrollView`.
struct HorizontalScrollWheelBridge: NSViewRepresentable {
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        private weak var anchorView: NSView?
        private var eventMonitor: Any?

        func attach(to view: NSView) {
            anchorView = view
            guard eventMonitor == nil else { return }

            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.handleScrollWheel(event)
            }
        }

        func detach() {
            if let monitor = eventMonitor {
                NSEvent.removeMonitor(monitor)
                eventMonitor = nil
            }
            anchorView = nil
        }

        private func handleScrollWheel(_ event: NSEvent) -> NSEvent? {
            guard let view = anchorView,
                  let window = view.window,
                  event.window === window else {
                return event
            }

            // Only intercept when pointer is inside the carousel viewport
            let frameInWindow = view.convert(view.bounds, to: nil)
            guard frameInWindow.contains(event.locationInWindow) else {
                return event
            }

            let deltaY = event.scrollingDeltaY
            let deltaX = event.scrollingDeltaX

            // Let genuine horizontal scrolling (trackpad horizontal swipe / tilt wheel) pass through untouched
            guard abs(deltaY) > abs(deltaX), abs(deltaY) > 0.01 else {
                return event
            }

            guard let scrollView = findHorizontalScrollView(near: view),
                  let documentView = scrollView.documentView else {
                return event
            }

            let clipView = scrollView.contentView
            let visibleWidth = clipView.bounds.width
            let documentWidth = documentView.bounds.width
            let maxOffsetX = max(0, documentWidth - visibleWidth)
            guard maxOffsetX > 0 else { return event }

            let step = event.hasPreciseScrollingDeltas ? deltaY : (deltaY * 28.0)
            let newX = (clipView.bounds.origin.x - step).clamped(to: 0...maxOffsetX)
            let newOrigin = NSPoint(x: newX, y: clipView.bounds.origin.y)

            clipView.scroll(to: newOrigin)
            scrollView.reflectScrolledClipView(clipView)
            return nil
        }

        private func findHorizontalScrollView(near view: NSView) -> NSScrollView? {
            if let enclosing = view.enclosingScrollView, enclosing.documentView != nil {
                return enclosing
            }

            // Walk up a couple of SwiftUI host containers and search descendants for the carousel's NSScrollView
            var ancestor: NSView? = view.superview
            for _ in 0..<4 {
                guard let container = ancestor else { break }
                if let scrollView = firstScrollView(in: container, overlapping: view) {
                    return scrollView
                }
                ancestor = container.superview
            }
            return nil
        }

        private func firstScrollView(in root: NSView, overlapping target: NSView) -> NSScrollView? {
            if let scrollView = root as? NSScrollView, scrollView.documentView != nil {
                let svRect = scrollView.convert(scrollView.bounds, to: nil)
                let targetRect = target.convert(target.bounds, to: nil)
                if svRect.intersects(targetRect) {
                    return scrollView
                }
            }
            for subview in root.subviews {
                if let found = firstScrollView(in: subview, overlapping: target) {
                    return found
                }
            }
            return nil
        }
    }
}

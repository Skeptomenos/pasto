import AppKit
import SwiftUI

/// Signature macOS Paste visual card with colored app header, source app icon,
/// semantic content body preview, and crisp blue selection ring.
struct PasteCardView: View {
    @ObservedObject var decorator: ClipboardItemDecorator
    let index: Int
    let isSelected: Bool
    let isCompact: Bool
    var searchQuery: String = ""
    var onSelect: () -> Void = {}
    var onActivate: () -> Void = {}
    var onCardClick: ((_ forcePlainText: Bool, _ clickCount: Int, _ timestamp: TimeInterval) -> Bool)? = nil
    var dragItemProvider: (() -> NSItemProvider)? = nil

    @State private var isHovered: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var cardWidth: CGFloat {
        isCompact ? Constants.compactCardWidth : Constants.standardCardWidth
    }

    private var headerHeight: CGFloat {
        isCompact ? 36 : 46
    }

    private var cardCornerRadius: CGFloat { 16 }

    private var categoryColor: Color? {
        guard let hex = decorator.categoryColorHex else { return nil }
        return Color(hex: hex)
    }

    private var prefersLightCategoryText: Bool {
        guard let hex = decorator.categoryColorHex else { return false }
        return ColorParser.parse(hex)?.prefersLightForeground ?? true
    }

    private var neutralHeaderBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.20, green: 0.206, blue: 0.232)
            : Color(red: 0.935, green: 0.94, blue: 0.952)
    }

    private var cardSurfaceColor: Color {
        Self.surfaceColor(for: colorScheme)
    }

    private var headerPrimaryColor: Color {
        if categoryColor != nil {
            return prefersLightCategoryText ? Color.white : Color.black.opacity(0.86)
        }
        return Color.primary
    }

    private var headerSecondaryColor: Color {
        if categoryColor != nil {
            return prefersLightCategoryText ? Color.white.opacity(0.84) : Color.black.opacity(0.64)
        }
        return Color.secondary
    }

    private var selectionRingColor: Color {
        Color(hex: "#0A84FF") ?? .accentColor
    }

    static func surfaceColor(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.145, green: 0.148, blue: 0.168)
            : Color.white
    }

    var body: some View {
        VStack(spacing: 0) {
            cardHeader
            cardBody
        }
        .frame(width: cardWidth)
        .frame(maxHeight: .infinity)
        .background(cardSurfaceColor)
        .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: cardCornerRadius + 1.5, style: .continuous)
                    .stroke(selectionRingColor, lineWidth: 2.5)
                    .padding(-1.25)
            } else {
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: isHovered ? 1.25 : 0.75)
            }
        }
        .shadow(
            color: shadowColor,
            radius: shadowRadius,
            x: 0,
            y: shadowYOffset
        )
        .contentShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .background {
            if let onCardClick {
                CardMouseClickBridge(onLeftMouseDown: onCardClick)
            }
        }
        .modifier(OptionalCardDragModifier(dragItemProvider: dragItemProvider))
        .modifier(LegacyCardTapFallbackModifier(
            isEnabled: onCardClick == nil,
            onSelect: onSelect,
            onActivate: onActivate
        ))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction {
            onActivate()
        }
    }

    static func headerSubtitle(sourceAppName: String?, createdAt: Date, isCompact: Bool) -> String {
        let timeText = isCompact ? createdAt.pasteCompactTimeString : createdAt.pasteRelativeTimeString
        if let app = sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            return "\(app) · \(timeText)"
        }
        return timeText
    }

    // MARK: - Card Header

    private var cardHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(decorator.headerTitle)
                    .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                    .foregroundStyle(headerPrimaryColor)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(
                    Self.headerSubtitle(
                        sourceAppName: decorator.sourceAppName,
                        createdAt: decorator.createdAt,
                        isCompact: isCompact
                    )
                )
                .font(.system(size: isCompact ? 10 : 11, weight: .regular))
                .foregroundStyle(headerSecondaryColor)
                .lineLimit(1)
                .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            headerIconView
        }
        .padding(.leading, 12)
        .padding(.trailing, isCompact ? 8 : 10)
        .frame(height: headerHeight)
        .frame(maxWidth: .infinity)
        .background {
            if let categoryColor {
                ZStack {
                    categoryColor
                    LinearGradient(
                        colors: [Color.white.opacity(0.10), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            } else {
                neutralHeaderBackground
            }
        }
        .overlay(alignment: .bottom) {
            if categoryColor == nil {
                Rectangle()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                    .frame(height: 0.5)
            }
        }
    }

    @ViewBuilder
    private var headerIconView: some View {
        if let appIcon = decorator.sourceAppIcon {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: isCompact ? 26 : 34, height: isCompact ? 26 : 34)
                .shadow(color: .black.opacity(categoryColor != nil ? 0.20 : 0.12), radius: 3, x: 0, y: 1.5)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: isCompact ? 6.5 : 8, style: .continuous)
                    .fill(
                        categoryColor != nil
                            ? headerPrimaryColor.opacity(0.20)
                            : Color.primary.opacity(0.08)
                    )
                    .frame(width: isCompact ? 24 : 28, height: isCompact ? 24 : 28)

                Image(systemName: decorator.cardKind.systemImage)
                    .font(.system(size: isCompact ? 12 : 14, weight: .semibold))
                    .foregroundStyle(categoryColor != nil ? headerPrimaryColor : Color.secondary)
            }
        }
    }

    // MARK: - Card Body Dispatch

    @ViewBuilder
    private var cardBody: some View {
        switch decorator.cardKind {
        case .text:
            TextCardBodyView(
                decorator: decorator,
                index: index,
                isCompact: isCompact,
                searchQuery: searchQuery,
                surfaceColor: cardSurfaceColor
            )
        case .code:
            CodeCardBodyView(
                decorator: decorator,
                index: index,
                isCompact: isCompact
            )
        case .link:
            LinkCardBodyView(
                decorator: decorator,
                index: index,
                isCompact: isCompact
            )
        case .image:
            ImageCardBodyView(
                decorator: decorator,
                index: index,
                isCompact: isCompact
            )
        case .color:
            ColorCardBodyView(
                decorator: decorator,
                index: index,
                isCompact: isCompact
            )
        case .file:
            FileCardBodyView(
                decorator: decorator,
                index: index,
                isCompact: isCompact
            )
        }
    }

    // MARK: - Visual Elevation Helpers

    private var borderColor: Color {
        if colorScheme == .dark {
            return Color.white.opacity(isHovered ? 0.22 : 0.10)
        }
        return Color.black.opacity(isHovered ? 0.16 : 0.08)
    }

    private var shadowColor: Color {
        if isSelected {
            return Color.black.opacity(colorScheme == .dark ? 0.44 : 0.20)
        }
        if isHovered {
            return Color.black.opacity(colorScheme == .dark ? 0.36 : 0.15)
        }
        return Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10)
    }

    private var shadowRadius: CGFloat {
        if isSelected { return 10 }
        if isHovered { return 9 }
        return 6
    }

    private var shadowYOffset: CGFloat {
        if isSelected { return 4 }
        if isHovered { return 3.5 }
        return 2.5
    }

    private var accessibilityDescription: String {
        let appPart = decorator.sourceAppName.map { " from \($0)" } ?? ""
        return "\(decorator.headerTitle)\(appPart), \(decorator.previewText)"
    }
}

private struct OptionalCardDragModifier: ViewModifier {
    let dragItemProvider: (() -> NSItemProvider)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let dragItemProvider {
            content.onDrag(dragItemProvider)
        } else {
            content
        }
    }
}

private struct LegacyCardTapFallbackModifier: ViewModifier {
    let isEnabled: Bool
    let onSelect: () -> Void
    let onActivate: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .onTapGesture(count: 2, perform: onActivate)
                .simultaneousGesture(TapGesture(count: 1).onEnded { onSelect() })
        } else {
            content
        }
    }
}

/// Native AppKit mouse-click monitor for cards/rows that also host SwiftUI `.onDrag`.
/// SwiftUI's `TapGesture(count: 1)` ignores `NSEvent.clickCount == 2`, and `.onTapGesture(count: 2)`
/// is invalidated when `.onDrag` + `isSelected` mutate on Click #1. Observing `.leftMouseDown`
/// at the AppKit level gives 0ms single-click selection, rock-solid double-click paste, and
/// untouched pass-through for `.onDrag` and context menus.
struct CardMouseClickBridge: NSViewRepresentable {
    var leadingExclusionWidth: CGFloat = 0
    var onLeftMouseDown: (_ shiftHeld: Bool, _ clickCount: Int, _ timestamp: TimeInterval) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(leadingExclusionWidth: leadingExclusionWidth, onLeftMouseDown: onLeftMouseDown)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.leadingExclusionWidth = leadingExclusionWidth
        context.coordinator.onLeftMouseDown = onLeftMouseDown
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.leadingExclusionWidth = leadingExclusionWidth
        context.coordinator.onLeftMouseDown = onLeftMouseDown
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        var leadingExclusionWidth: CGFloat
        var onLeftMouseDown: (_ shiftHeld: Bool, _ clickCount: Int, _ timestamp: TimeInterval) -> Bool
        private weak var anchorView: NSView?
        private var eventMonitor: Any?

        init(
            leadingExclusionWidth: CGFloat,
            onLeftMouseDown: @escaping (_ shiftHeld: Bool, _ clickCount: Int, _ timestamp: TimeInterval) -> Bool
        ) {
            self.leadingExclusionWidth = leadingExclusionWidth
            self.onLeftMouseDown = onLeftMouseDown
        }

        func attach(to view: NSView) {
            anchorView = view
            guard eventMonitor == nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                return self.handleMouseDown(event)
            }
        }

        func detach() {
            if let monitor = eventMonitor {
                NSEvent.removeMonitor(monitor)
                eventMonitor = nil
            }
            anchorView = nil
        }

        private func handleMouseDown(_ event: NSEvent) -> NSEvent? {
            guard let view = anchorView,
                  let window = view.window,
                  window.isVisible,
                  event.window === window,
                  !event.modifierFlags.contains(.control) else {
                return event
            }

            var rect = view.convert(view.bounds, to: nil)
            if leadingExclusionWidth > 0 {
                rect.origin.x += leadingExclusionWidth
                rect.size.width = max(0, rect.size.width - leadingExclusionWidth)
            }
            if let clipView = view.enclosingScrollView?.contentView {
                let clipRect = clipView.convert(clipView.bounds, to: nil)
                rect = rect.intersection(clipRect)
            }
            guard !rect.isNull, !rect.isEmpty, rect.contains(event.locationInWindow) else {
                return event
            }

            let shiftHeld = event.modifierFlags.contains(.shift)
            let didPasteAndDismiss = onLeftMouseDown(shiftHeld, event.clickCount, event.timestamp)
            return didPasteAndDismiss ? nil : event
        }
    }
}

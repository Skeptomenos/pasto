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

    @State private var isHovered: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var cardWidth: CGFloat {
        isCompact ? Constants.compactCardWidth : Constants.standardCardWidth
    }

    private var headerHeight: CGFloat {
        isCompact ? 36 : 46
    }

    private var cardCornerRadius: CGFloat { 16 }

    private var isColorCard: Bool {
        decorator.cardKind == .color && decorator.parsedColor != nil
    }

    private var headerColor: Color {
        if let parsed = decorator.parsedColor, decorator.cardKind == .color {
            return parsed.swiftUIColor
        }
        return Color(hex: decorator.headerColorHex) ?? .accentColor
    }

    private var cardSurfaceColor: Color {
        if isColorCard, let parsed = decorator.parsedColor {
            return parsed.swiftUIColor
        }
        return Self.surfaceColor(for: colorScheme)
    }

    private var headerForegroundColor: Color {
        if decorator.cardKind == .color, decorator.parsedColor?.prefersLightForeground == false {
            return Color.black.opacity(0.85)
        }
        return Color.white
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
        .onTapGesture(count: 2) {
            onActivate()
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                onSelect()
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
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
                    .foregroundStyle(headerForegroundColor)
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
                .foregroundStyle(headerForegroundColor.opacity(0.84))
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
            if !isColorCard {
                ZStack {
                    headerColor
                    LinearGradient(
                        colors: [Color.white.opacity(0.10), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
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
                .shadow(color: .black.opacity(0.20), radius: 3, x: 0, y: 1.5)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: isCompact ? 6.5 : 8, style: .continuous)
                    .fill(headerForegroundColor.opacity(0.22))
                    .frame(width: isCompact ? 24 : 28, height: isCompact ? 24 : 28)

                Image(systemName: decorator.cardKind.systemImage)
                    .font(.system(size: isCompact ? 12 : 14, weight: .semibold))
                    .foregroundStyle(headerForegroundColor)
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

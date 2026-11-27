import AppKit
import SwiftUI

// MARK: - Formatting Helpers

enum PasteCardTextFormatter {
    static let maxPreviewLength = 600

    /// Normalizes RTF attributed text for crisp Paste card display: removes unreadable
    /// foreground colors, strips background colors, normalizes font sizes while preserving
    /// bold/italic traits, and optionally highlights search query matches.
    static func normalizedRichText(
        from nsAttributedString: NSAttributedString,
        colorScheme: ColorScheme,
        fontSize: CGFloat = 12.5,
        searchQuery: String = ""
    ) -> AttributedString {
        let length = min(nsAttributedString.length, maxPreviewLength)
        let truncated = nsAttributedString.attributedSubstring(from: NSRange(location: 0, length: length))
        let mutable = NSMutableAttributedString(attributedString: truncated)
        let fullRange = NSRange(location: 0, length: mutable.length)

        mutable.removeAttribute(.backgroundColor, range: fullRange)

        mutable.enumerateAttribute(.foregroundColor, in: fullRange, options: []) { value, range, _ in
            if let color = value as? NSColor,
               RichTextColorNormalizer.isUnreadable(color, colorScheme: colorScheme) {
                mutable.removeAttribute(.foregroundColor, range: range)
            }
        }

        mutable.enumerateAttribute(.font, in: fullRange, options: []) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let traits = NSFontManager.shared.traits(of: font)
            let baseFamily = NSFont.systemFont(ofSize: fontSize).familyName ?? ""
            var newFont = NSFont.systemFont(ofSize: fontSize)

            if traits.contains(.boldFontMask) && traits.contains(.italicFontMask) {
                if let boldItalic = NSFontManager.shared.font(
                    withFamily: baseFamily,
                    traits: [.boldFontMask, .italicFontMask],
                    weight: 0,
                    size: fontSize
                ) {
                    newFont = boldItalic
                } else {
                    newFont = NSFont.boldSystemFont(ofSize: fontSize)
                }
            } else if traits.contains(.boldFontMask) {
                newFont = NSFont.boldSystemFont(ofSize: fontSize)
            } else if traits.contains(.italicFontMask) {
                if let italic = NSFontManager.shared.font(
                    withFamily: baseFamily,
                    traits: .italicFontMask,
                    weight: 5,
                    size: fontSize
                ) {
                    newFont = italic
                }
            }
            mutable.addAttribute(.font, value: newFont, range: range)
        }

        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            let highlightColor = NSColor.systemYellow.withAlphaComponent(colorScheme == .dark ? 0.36 : 0.48)
            let nsString = mutable.string as NSString
            var searchRange = NSRange(location: 0, length: nsString.length)
            while searchRange.location < nsString.length {
                let found = nsString.range(
                    of: trimmedQuery,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchRange
                )
                guard found.location != NSNotFound else { break }
                mutable.addAttribute(.backgroundColor, value: highlightColor, range: found)
                let nextLocation = found.location + max(found.length, 1)
                searchRange = NSRange(location: nextLocation, length: nsString.length - nextLocation)
            }
        }

        if let swiftAttr = try? AttributedString(mutable, including: \.appKit) {
            return swiftAttr
        }
        return AttributedString(truncated.string)
    }

    /// Produces a plain text AttributedString with optional soft yellow search query highlights.
    static func highlightedPlainText(
        _ rawText: String,
        searchQuery: String,
        colorScheme: ColorScheme
    ) -> AttributedString {
        let snippet = rawText.count > maxPreviewLength
            ? String(rawText.prefix(maxPreviewLength))
            : rawText
        var attributed = AttributedString(snippet)

        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return attributed }

        let highlightColor = Color.yellow.opacity(colorScheme == .dark ? 0.36 : 0.48)
        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart..<attributed.endIndex].range(
                  of: trimmedQuery,
                  options: [.caseInsensitive, .diacriticInsensitive]
              ) {
            attributed[range].backgroundColor = highlightColor
            searchStart = range.upperBound
        }
        return attributed
    }

    /// Formats character count for text card footers ("1 character", "175 characters").
    static func characterCountLabel(_ count: Int) -> String {
        if count == 1 {
            return String(localized: "1 character")
        }
        return "\(count) \(String(localized: "characters"))"
    }

    /// Formats line & character metadata for code cards.
    static func codeMetadataLabel(for text: String) -> String {
        let lines = text.components(separatedBy: .newlines).count
        let chars = text.count
        if lines > 1 {
            return "\(lines) lines · \(chars) chars"
        }
        return characterCountLabel(chars)
    }

    /// Formats byte counts cleanly for image/file fallbacks.
    static func formattedByteSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    /// Returns a compact parent folder path with `~` home substitution.
    static func shortenedParentPath(for url: URL) -> String {
        let parent = url.deletingLastPathComponent().path
        let home = NSHomeDirectory()
        if parent == home {
            return "~"
        }
        if parent.hasPrefix(home + "/") {
            return "~" + String(parent.dropFirst(home.count))
        }
        return parent
    }

    /// Extracts a single uppercase monogram letter for offline link preview emblems.
    static func domainMonogram(for hostDisplay: String?, fallbackURL: String?) -> String {
        let source = hostDisplay ?? fallbackURL ?? ""
        for char in source {
            if char.isLetter || char.isNumber {
                return String(char).uppercased()
            }
        }
        return "L"
    }
}

// MARK: - Shared Card Metadata Footer

struct CardPinboardDots: View {
    let pinboards: [Pinboard]
    let isPinned: Bool

    var body: some View {
        HStack(spacing: 3) {
            if !pinboards.isEmpty {
                ForEach(Array(pinboards.prefix(4)), id: \.id) { board in
                    Circle()
                        .fill(board.swiftUIColor)
                        .frame(width: 6, height: 6)
                }
            } else if isPinned {
                Image(systemName: "star.fill")
                    .font(.system(size: 7.5))
                    .foregroundStyle(.yellow)
            }
        }
    }
}

struct CardMetadataFooter: View {
    let pinboards: [Pinboard]
    let isPinned: Bool
    let index: Int
    let label: String
    var foregroundColor: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            CardPinboardDots(pinboards: pinboards, isPinned: isPinned)
                .frame(minWidth: 22, alignment: .leading)

            Spacer(minLength: 2)

            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(foregroundColor)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 2)

            Group {
                if index >= 1 && index <= 9 {
                    Text("⌘\(index)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(foregroundColor)
                }
            }
            .frame(minWidth: 22, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
    }
}

// MARK: - 1. Text & Rich Text Card Body

struct TextCardBodyView: View {
    @ObservedObject var decorator: ClipboardItemDecorator
    let index: Int
    let isCompact: Bool
    let searchQuery: String
    let surfaceColor: Color

    @Environment(\.colorScheme) private var colorScheme

    private var fontSize: CGFloat {
        isCompact ? 11.5 : 12.5
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                textContentView
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 12)
                    .padding(.top, isCompact ? 8 : 10)
                    .padding(.bottom, 4)
                    .clipped()

                LinearGradient(
                    colors: [surfaceColor.opacity(0), surfaceColor],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 20)
                .allowsHitTesting(false)
            }

            CardMetadataFooter(
                pinboards: decorator.pinboards,
                isPinned: decorator.isPinned,
                index: index,
                label: PasteCardTextFormatter.characterCountLabel(decorator.characterCount)
            )
        }
    }

    @ViewBuilder
    private var textContentView: some View {
        if let nsAttributed = decorator.attributedString {
            Text(
                PasteCardTextFormatter.normalizedRichText(
                    from: nsAttributed,
                    colorScheme: colorScheme,
                    fontSize: fontSize,
                    searchQuery: searchQuery
                )
            )
            .lineSpacing(2)
            .multilineTextAlignment(.leading)
        } else {
            Text(
                PasteCardTextFormatter.highlightedPlainText(
                    decorator.textContent ?? "",
                    searchQuery: searchQuery,
                    colorScheme: colorScheme
                )
            )
            .font(.system(size: fontSize))
            .foregroundStyle(.primary)
            .lineSpacing(2)
            .multilineTextAlignment(.leading)
        }
    }
}

// MARK: - 2. Code Card Body

struct CodeCardBodyView: View {
    @ObservedObject var decorator: ClipboardItemDecorator
    let index: Int
    let isCompact: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var codeSurfaceColor: Color {
        colorScheme == .dark
            ? Color(red: 0.12, green: 0.13, blue: 0.17)
            : Color(red: 0.965, green: 0.97, blue: 0.985)
    }

    var body: some View {
        let code = decorator.textContent ?? ""
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Text(
                    CodeDetector.highlightedAttributedString(
                        for: code,
                        colorScheme: colorScheme,
                        maxLength: PasteCardTextFormatter.maxPreviewLength,
                        fontSize: isCompact ? 10.5 : 11.2
                    )
                )
                .lineSpacing(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 11)
                .padding(.top, isCompact ? 7 : 9)
                .padding(.bottom, 4)
                .clipped()

                LinearGradient(
                    colors: [codeSurfaceColor.opacity(0), codeSurfaceColor],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 18)
                .allowsHitTesting(false)
            }

            CardMetadataFooter(
                pinboards: decorator.pinboards,
                isPinned: decorator.isPinned,
                index: index,
                label: PasteCardTextFormatter.codeMetadataLabel(for: code)
            )
        }
        .background(codeSurfaceColor)
    }
}

// MARK: - 3. Link Card Body

struct LinkCardBodyView: View {
    @ObservedObject var decorator: ClipboardItemDecorator
    let index: Int
    let isCompact: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var tintColor: Color {
        Color(hex: decorator.headerColorHex) ?? .accentColor
    }

    var body: some View {
        VStack(spacing: 0) {
            // Hero OpenGraph preview or tasteful gradient fallback
            Color.clear
                .overlay {
                    if let previewImage = decorator.linkPreviewImage {
                        Image(nsImage: previewImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                    } else {
                        offlineLinkHero
                    }
                }
                .clipped()

            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                .frame(height: 0.5)

            // Bottom title + domain strip
            VStack(alignment: .leading, spacing: 2) {
                Text(decorator.linkTitle ?? decorator.urlHostDisplay ?? String(localized: "Link"))
                    .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 4) {
                    if !decorator.pinboards.isEmpty || decorator.isPinned {
                        CardPinboardDots(pinboards: decorator.pinboards, isPinned: decorator.isPinned)
                    }

                    Text(decorator.urlHostDisplay ?? decorator.detectedURL ?? "")
                        .font(.system(size: isCompact ? 10 : 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if index >= 1 && index <= 9 {
                        Text("⌘\(index)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, isCompact ? 7 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var offlineLinkHero: some View {
        let monogram = PasteCardTextFormatter.domainMonogram(
            for: decorator.urlHostDisplay,
            fallbackURL: decorator.detectedURL
        )

        return ZStack {
            LinearGradient(
                colors: [
                    tintColor.opacity(colorScheme == .dark ? 0.24 : 0.14),
                    tintColor.opacity(colorScheme == .dark ? 0.08 : 0.04)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(tintColor.opacity(colorScheme == .dark ? 0.16 : 0.10))
                .frame(width: 96, height: 96)
                .offset(x: 42, y: -24)
                .blur(radius: 10)

            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color.white.opacity(0.10)
                                : Color.white.opacity(0.88)
                        )
                        .frame(width: isCompact ? 38 : 46, height: isCompact ? 38 : 46)
                        .shadow(color: .black.opacity(0.08), radius: 5, x: 0, y: 2)

                    HStack(spacing: 2) {
                        Image(systemName: "safari")
                            .font(.system(size: isCompact ? 13 : 15, weight: .medium))
                            .foregroundStyle(tintColor)
                        Text(monogram)
                            .font(.system(size: isCompact ? 13 : 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                    }
                }

                if !isCompact, let host = decorator.urlValue?.host {
                    Text(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
            }
        }
    }
}

// MARK: - 4. Image Card Body

struct ImageCardBodyView: View {
    @ObservedObject var decorator: ClipboardItemDecorator
    let index: Int
    let isCompact: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var dimensionPillText: String {
        if let dims = decorator.imageDimensionsText {
            return dims
        }
        if decorator.totalSizeBytes > 0 {
            return PasteCardTextFormatter.formattedByteSize(decorator.totalSizeBytes)
        }
        return String(localized: "Image")
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image = decorator.thumbnailImage {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.secondary.opacity(colorScheme == .dark ? 0.16 : 0.08)
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                ZStack {
                    // Center floating dimension pill (matches Paste mas-1.png & cards.png)
                    Text(dimensionPillText)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.black.opacity(0.52))
                        )

                    HStack {
                        if !decorator.pinboards.isEmpty || decorator.isPinned {
                            CardPinboardDots(pinboards: decorator.pinboards, isPinned: decorator.isPinned)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.black.opacity(0.45))
                                )
                        }

                        Spacer()

                        if index >= 1 && index <= 9 {
                            Text("⌘\(index)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.black.opacity(0.48))
                                )
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
    }
}

// MARK: - 5. Color Swatch Card Body

struct ColorCardBodyView: View {
    @ObservedObject var decorator: ClipboardItemDecorator
    let index: Int
    let isCompact: Bool

    private var foregroundColor: Color {
        (decorator.parsedColor?.prefersLightForeground ?? true)
            ? Color.white
            : Color.black.opacity(0.85)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 4)

            VStack(spacing: 4) {
                Text(decorator.parsedColor?.hex ?? decorator.textContent ?? "")
                    .font(.system(size: isCompact ? 14 : 16, weight: .semibold, design: .monospaced))
                    .foregroundStyle(foregroundColor)
                    .lineLimit(1)

                if let rgb = decorator.parsedColor?.rgbString {
                    Text(rgb)
                        .font(.system(size: isCompact ? 10 : 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(foregroundColor.opacity(0.78))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                CardPinboardDots(pinboards: decorator.pinboards, isPinned: decorator.isPinned)
                    .frame(minWidth: 22, alignment: .leading)

                Spacer()

                if index >= 1 && index <= 9 {
                    Text("⌘\(index)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(foregroundColor.opacity(0.76))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 6. File Card Body

struct FileCardBodyView: View {
    @ObservedObject var decorator: ClipboardItemDecorator
    let index: Int
    let isCompact: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var primaryTitle: String {
        guard let urls = decorator.fileURLs, !urls.isEmpty else {
            return String(localized: "File")
        }
        if urls.count == 1 {
            return urls[0].lastPathComponent
        }
        return "\(urls.count) \(String(localized: "files"))"
    }

    private var secondarySubtitle: String {
        guard let urls = decorator.fileURLs, !urls.isEmpty else {
            return ""
        }
        if urls.count == 1 {
            return PasteCardTextFormatter.shortenedParentPath(for: urls[0])
        }
        return urls.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let qlPreview = decorator.fileThumbnailImage {
                    Image(nsImage: qlPreview)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(
                            maxWidth: isCompact ? 96 : 124,
                            maxHeight: isCompact ? 68 : 102
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.75)
                        }
                        .shadow(color: .black.opacity(0.14), radius: 4, x: 0, y: 2)
                } else if let icon = decorator.fileURLs?.first?.fileIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: isCompact ? 46 : 58, height: isCompact ? 46 : 58)
                        .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1.5)
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: isCompact ? 34 : 42))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 12)
            .padding(.top, 8)

            VStack(spacing: 2) {
                Text(primaryTitle)
                    .font(.system(size: isCompact ? 11.5 : 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 4) {
                    if !decorator.pinboards.isEmpty || decorator.isPinned {
                        CardPinboardDots(pinboards: decorator.pinboards, isPinned: decorator.isPinned)
                    }

                    Text(secondarySubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if index >= 1 && index <= 9 {
                        Spacer(minLength: 4)
                        Text("⌘\(index)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, isCompact ? 7 : 9)
        }
    }
}

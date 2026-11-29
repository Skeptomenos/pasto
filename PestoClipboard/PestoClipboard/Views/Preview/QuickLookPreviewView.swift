import AppKit
import SwiftUI

// MARK: - Quick Look Metrics

struct QuickLookMetrics: Equatable {
    let formattedTimestamp: String
    let primaryMetric: String
    let characterCount: Int
    let wordCount: Int
    let lineCount: Int
    let byteCount: Int64

    static func compute(for item: ClipboardItem) -> QuickLookMetrics {
        let timestampFormatter = DateFormatter()
        timestampFormatter.dateStyle = .medium
        timestampFormatter.timeStyle = .short
        let formattedTimestamp = timestampFormatter.string(from: item.createdAt)

        let text = item.textContent ?? ""
        let charCount = text.count
        let words = text.split { $0.isWhitespace || $0.isNewline }.count
        let lines = text.isEmpty ? 0 : text.components(separatedBy: .newlines).count

        let byteCount: Int64
        if item.totalSizeBytes > 0 {
            byteCount = item.totalSizeBytes
        } else if let imageData = item.imageData {
            byteCount = Int64(imageData.count)
        } else if let textData = item.textContent?.data(using: .utf8) {
            byteCount = Int64(textData.count)
        } else {
            byteCount = 0
        }

        let byteFormatter = ByteCountFormatter()
        byteFormatter.countStyle = .file
        let sizeString = byteCount > 0 ? byteFormatter.string(fromByteCount: byteCount) : nil

        let primaryMetric: String
        switch item.cardKind {
        case .text, .code:
            var parts: [String] = [
                "\(charCount) \(charCount == 1 ? String(localized: "char") : String(localized: "chars"))",
                "\(words) \(words == 1 ? String(localized: "word") : String(localized: "words"))",
                "\(lines) \(lines == 1 ? String(localized: "line") : String(localized: "lines"))"
            ]
            if let sizeString {
                parts.append(sizeString)
            }
            primaryMetric = parts.joined(separator: " · ")

        case .image:
            var parts: [String] = []
            if let dims = item.imageDimensionsText {
                parts.append(dims)
            }
            if let sizeString {
                parts.append(sizeString)
            }
            primaryMetric = parts.isEmpty ? String(localized: "Image") : parts.joined(separator: " · ")

        case .link:
            var parts: [String] = []
            if let host = item.urlHostDisplay {
                parts.append(host)
            }
            if let sizeString {
                parts.append(sizeString)
            }
            primaryMetric = parts.isEmpty ? String(localized: "Web Link") : parts.joined(separator: " · ")

        case .color:
            if let color = item.parsedColor {
                primaryMetric = "\(color.hex) · \(color.rgbString)"
            } else {
                primaryMetric = String(localized: "Color Swatch")
            }

        case .file:
            let count = item.fileURLs?.count ?? 0
            var parts: [String] = [
                count == 1 ? String(localized: "1 file") : String(localized: "\(count) files")
            ]
            if let sizeString {
                parts.append(sizeString)
            }
            primaryMetric = parts.joined(separator: " · ")
        }

        return QuickLookMetrics(
            formattedTimestamp: formattedTimestamp,
            primaryMetric: primaryMetric,
            characterCount: charCount,
            wordCount: words,
            lineCount: lines,
            byteCount: byteCount
        )
    }
}

// MARK: - Quick Look Preview View

struct QuickLookPreviewView: View {
    @ObservedObject var item: ClipboardItem
    @ObservedObject var historyManager: ClipboardHistoryManager
    let targetAppName: String?
    let onPaste: (ClipboardItem, Bool) -> Void
    let onClose: () -> Void

    @ObservedObject private var settings = SettingsManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var copiedBadgeText: String?
    @State private var isRunningOCR = false
    @State private var showOCRTranscript = false
    @State private var ocrStatusMessage: String?
    @State private var fileThumbnail: NSImage?
    @State private var loadedFileURL: URL?

    private var metrics: QuickLookMetrics {
        QuickLookMetrics.compute(for: item)
    }

    private var categoryColor: Color? {
        guard let hex = item.categoryColorHex else { return nil }
        return Color(hex: hex)
    }

    private var headerColor: Color {
        if let categoryColor {
            return categoryColor
        }
        return colorScheme == .dark
            ? Color(red: 0.20, green: 0.206, blue: 0.232)
            : Color(red: 0.935, green: 0.94, blue: 0.952)
    }

    private var headerAccentColor: Color {
        categoryColor ?? Color.secondary
    }

    private var headerPrefersLightText: Bool {
        guard let hex = item.categoryColorHex else {
            return colorScheme == .dark
        }
        return ColorParser.parse(hex)?.prefersLightForeground ?? true
    }

    private var headerPrimaryText: Color {
        if categoryColor != nil {
            return headerPrefersLightText ? .white : Color.black.opacity(0.86)
        }
        return Color.primary
    }

    private var headerSecondaryText: Color {
        if categoryColor != nil {
            return headerPrefersLightText ? Color.white.opacity(0.82) : Color.black.opacity(0.62)
        }
        return Color.secondary
    }

    private var headerTitle: String {
        item.effectiveHeaderTitle
    }

    private var sourceAppIcon: NSImage? {
        SourceAppHelper.shared.icon(bundleID: item.sourceAppBundleID, bundlePath: item.sourceAppPath)
    }

    private var pasteButtonTitle: String {
        if let targetAppName, !targetAppName.isEmpty {
            return String(localized: "Paste to \(targetAppName)")
        }
        return String(localized: "Paste")
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            previewBody
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .opacity(0.6)

            bottomActionBar
        }
        .background(cardSurfaceBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.20), radius: 24, x: 0, y: 12)
        .task(id: item.id) {
            ocrStatusMessage = nil
            copiedBadgeText = nil
            showOCRTranscript = false
            await loadFileThumbnailIfNeeded()
        }
    }

    // MARK: - Surface

    @ViewBuilder
    private var cardSurfaceBackground: some View {
        if settings.useTransparentBackground {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                (colorScheme == .dark ? Color(red: 0.11, green: 0.11, blue: 0.13).opacity(0.72) : Color.white.opacity(0.78))
            }
        } else {
            colorScheme == .dark
                ? Color(red: 0.13, green: 0.13, blue: 0.15)
                : Color(nsColor: .windowBackgroundColor)
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            sourceBadge

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(headerPrimaryText)
                        .lineLimit(1)

                    if let appName = item.sourceAppName, !appName.isEmpty {
                        Text("· \(appName)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(headerSecondaryText)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 6) {
                    Text(metrics.formattedTimestamp)
                    Text("·")
                    Text(metrics.primaryMetric)
                }
                .font(.system(size: 11))
                .foregroundStyle(headerSecondaryText)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !item.availableFormatBadges.isEmpty {
                HStack(spacing: 4) {
                    ForEach(item.availableFormatBadges.prefix(4)) { badge in
                        Button {
                            if PasteHelper.writeSpecificFormat(uti: badge.uti, from: item, to: NSPasteboard.general) {
                                flashCopiedBadge("\(badge.label) Copied!")
                            }
                        } label: {
                            Text(badge.label)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(headerPrimaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(headerPrefersLightText ? 0.22 : 0.10))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Click to copy \(badge.label) (\(badge.uti))")
                    }
                }
            }

            if let board = item.primaryPinboard {
                HStack(spacing: 4) {
                    Circle()
                        .fill(board.swiftUIColor)
                        .frame(width: 8, height: 8)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.75), lineWidth: 1)
                        )
                        .help(board.name)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.black.opacity(headerPrefersLightText ? 0.18 : 0.08))
                .clipShape(Capsule())
            }

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(headerSecondaryText)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Close Quick Look (Space or Esc)"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(headerColor)
        .overlay(alignment: .bottom) {
            if categoryColor == nil {
                Rectangle()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                    .frame(height: 0.5)
            }
        }
    }

    @ViewBuilder
    private var sourceBadge: some View {
        if let appIcon = sourceAppIcon {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: Color.black.opacity(0.20), radius: 3, x: 0, y: 1)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(headerPrimaryText.opacity(0.16))
                    .frame(width: 32, height: 32)
                Image(systemName: item.cardKind.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(headerPrimaryText)
            }
        }
    }

    // MARK: - Tailored Rich Body

    @ViewBuilder
    private var previewBody: some View {
        switch item.cardKind {
        case .text:
            textBodyView
        case .code:
            codeBodyView
        case .image:
            imageBodyView
        case .link:
            linkBodyView
        case .color:
            colorBodyView
        case .file:
            fileBodyView
        }
    }

    // MARK: Text Body

    private var textBodyView: some View {
        ScrollView {
            Text(item.textContent ?? "")
                .font(.system(size: 13.5))
                .foregroundStyle(.primary)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(18)
        }
    }

    // MARK: Code Body

    private var codeBodyView: some View {
        let codeSurface = colorScheme == .dark
            ? Color(red: 0.118, green: 0.122, blue: 0.161)
            : Color(red: 0.965, green: 0.969, blue: 0.984)

        return ScrollView([.vertical, .horizontal]) {
            Text(CodeDetector.highlightedAttributedString(
                for: item.textContent ?? "",
                colorScheme: colorScheme,
                maxLength: 40_000,
                fontSize: 12.5
            ))
            .lineSpacing(3.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(16)
        }
        .background(codeSurface)
    }

    // MARK: Image Body

    private var imageBodyView: some View {
        VStack(spacing: 0) {
            ZStack {
                (colorScheme == .dark ? Color.black.opacity(0.25) : Color.black.opacity(0.04))

                if showOCRTranscript {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("Selectable Vision OCR Transcript", systemImage: "text.viewfinder")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            Text(item.ocrText ?? String(localized: "No text detected in this image."))
                                .font(.system(size: 13))
                                .lineSpacing(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .padding(16)
                    }
                    .background(colorScheme == .dark ? Color(red: 0.12, green: 0.13, blue: 0.16) : Color.white)
                } else if let image = item.fullImage ?? item.thumbnailImage {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(14)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text("Image unavailable")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 10) {
                if let dims = item.imageDimensionsText {
                    Label(dims, systemImage: "aspectratio")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Capsule())
                }

                if metrics.byteCount > 0 {
                    let sizeText = ByteCountFormatter.string(fromByteCount: metrics.byteCount, countStyle: .file)
                    Text(sizeText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Capsule())
                }

                Spacer()

                if let ocrStatusMessage {
                    Text(ocrStatusMessage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.green)
                        .transition(.opacity)
                }

                Button {
                    toggleSelectableOCRTranscript()
                } label: {
                    Label(showOCRTranscript ? "Show Image" : "Select Text", systemImage: showOCRTranscript ? "photo" : "character.textbox")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isRunningOCR || item.imageData == nil)

                Button {
                    copyTextFromImage()
                } label: {
                    HStack(spacing: 5) {
                        if isRunningOCR {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "text.viewfinder")
                        }
                        Text("Copy Text")
                    }
                    .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isRunningOCR || item.imageData == nil)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.03))
        }
    }

    // MARK: Link Body

    private var linkBodyView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let previewData = item.linkPreviewData, let previewImage = NSImage(data: previewData) {
                    Image(nsImage: previewImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity)
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                } else {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(headerAccentColor.opacity(0.16))
                                .frame(width: 48, height: 48)
                            Image(systemName: "globe")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(headerAccentColor)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.urlHostDisplay ?? String(localized: "Web Link"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("Webpage link preview")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let linkTitle = item.linkTitle, !linkTitle.isEmpty {
                        Text(linkTitle)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }

                    if let url = item.urlValue {
                        Text(url.absoluteString)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                            .textSelection(.enabled)

                        HStack(spacing: 8) {
                            Button {
                                NSWorkspace.shared.open(url)
                            } label: {
                                Label("Open in Browser", systemImage: "safari")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button {
                                copyPlainText(url.absoluteString, label: String(localized: "URL Copied!"))
                            } label: {
                                Label("Copy URL", systemImage: "doc.on.doc")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.top, 4)
                    } else if let text = item.textContent {
                        Text(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: Color Body

    @ViewBuilder
    private var colorBodyView: some View {
        if let parsed = item.parsedColor {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(parsed.swiftUIColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )
                        .shadow(color: parsed.swiftUIColor.opacity(0.35), radius: 10, x: 0, y: 4)

                    VStack(spacing: 4) {
                        Text(parsed.hex)
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .foregroundStyle(parsed.prefersLightForeground ? Color.white : Color.black.opacity(0.85))
                        Text(parsed.rgbString)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(parsed.prefersLightForeground ? Color.white.opacity(0.80) : Color.black.opacity(0.60))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 144)

                VStack(spacing: 8) {
                    colorCopyRow(label: "HEX", value: parsed.hex)
                    colorCopyRow(label: "RGB", value: parsed.rgbString)
                    colorCopyRow(label: "HSL", value: parsed.hslString)
                }
            }
            .padding(18)
        } else {
            textBodyView
        }
    }

    private func colorCopyRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .leading)

            Text(value)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            Spacer()

            Button {
                copyPlainText(value, label: "\(label) Copied!")
            } label: {
                Label("Copy \(label)", systemImage: "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: File Body

    private var fileBodyView: some View {
        let urls = item.fileURLs ?? []

        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                if let thumb = fileThumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .shadow(color: Color.black.opacity(0.14), radius: 4, x: 0, y: 2)
                } else if let first = urls.first, let icon = first.fileIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 56, height: 56)
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayText)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if let first = urls.first {
                        Text(first.deletingLastPathComponent().path)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(metrics.primaryMetric)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                if !urls.isEmpty {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(urls)
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(16)
            .background(Color.primary.opacity(0.03))

            Divider()

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(urls, id: \.self) { url in
                        HStack(spacing: 10) {
                            if let icon = url.fileIcon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 22, height: 22)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(url.lastPathComponent)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text(url.path)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if let sizeText = fileSizeString(for: url) {
                                Text(sizeText)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - Bottom Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(historyManager.pinboards) { board in
                    Button {
                        historyManager.toggleItem(item, in: board)
                    } label: {
                        HStack {
                            Image(nsImage: CardContextMenu.pinboardDotImage(color: board.nsColor))
                            Text(board.name)
                            if item.primaryPinboard == board {
                                Spacer()
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }

                if let assignedBoard = item.primaryPinboard {
                    Divider()
                    Button {
                        historyManager.clearItemCategory(item)
                    } label: {
                        Label("Remove from \"\(assignedBoard.name)\"", systemImage: "pin.slash")
                    }
                }

                if !historyManager.pinboards.isEmpty {
                    Divider()
                }

                Button {
                    ItemModalsController.shared.showCreatePinboardWindow(
                        historyManager: historyManager,
                        initialItem: item
                    )
                } label: {
                    Label("Create Pinboard...", systemImage: "plus")
                }
            } label: {
                Label("Pin", systemImage: item.primaryPinboard != nil ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            Button {
                ItemModalsController.shared.showRenameWindow(for: item, historyManager: historyManager)
            } label: {
                Label("Rename", systemImage: "pencil")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)

            if item.itemType == .text || item.itemType == .rtf {
                Button {
                    EditWindowController.shared.showEditWindow(for: item, historyManager: historyManager)
                } label: {
                    Label("Edit", systemImage: "square.and.pencil")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 4)

            if let copiedBadgeText {
                Text(copiedBadgeText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)
                    .transition(.opacity)
            }

            Button {
                PasteHelper.writeToClipboard(item: item, pasteboard: NSPasteboard.general, asPlainText: false)
                flashCopiedBadge(String(localized: "Copied!"))
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                onPaste(item, settings.plainTextMode)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.turn.down.left")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(pasteButtonTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(hex: "#0A84FF") ?? .accentColor)
                )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Actions & Helpers

    private func copyPlainText(_ text: String, label: String) {
        PasteHelper.writePlainText(text, to: NSPasteboard.general)
        flashCopiedBadge(label)
    }

    private func flashCopiedBadge(_ message: String) {
        withAnimation(.easeInOut(duration: 0.15)) {
            copiedBadgeText = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.easeInOut(duration: 0.2)) {
                if copiedBadgeText == message {
                    copiedBadgeText = nil
                }
            }
        }
    }

    private func toggleSelectableOCRTranscript() {
        if showOCRTranscript {
            showOCRTranscript = false
            return
        }

        guard let imageData = item.imageData else { return }
        let itemID = item.id
        isRunningOCR = true

        Task {
            let accurateText = await Task.detached(priority: .userInitiated) {
                MetadataEnrichmentService.recognizeText(in: imageData, accurate: true)
            }.value

            isRunningOCR = false
            if let accurateText, !accurateText.isEmpty {
                historyManager.applyOCRText(toItemWithID: itemID, ocrText: accurateText)
            }
            showOCRTranscript = true
        }
    }

    private func copyTextFromImage() {
        if let existingOCR = item.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !existingOCR.isEmpty {
            PasteHelper.writePlainText(existingOCR, to: NSPasteboard.general)
            flashOCRStatus(String(localized: "Copied!"))
            return
        }

        guard let imageData = item.imageData else { return }
        let itemID = item.id
        isRunningOCR = true

        Task {
            let recognized = await Task.detached(priority: .userInitiated) {
                MetadataEnrichmentService.recognizeText(in: imageData, accurate: true)
            }.value

            isRunningOCR = false
            if let recognized, !recognized.isEmpty {
                historyManager.applyOCRText(toItemWithID: itemID, ocrText: recognized)
                PasteHelper.writePlainText(recognized, to: NSPasteboard.general)
                flashOCRStatus(String(localized: "Copied!"))
            } else {
                flashOCRStatus(String(localized: "No text detected"))
            }
        }
    }

    private func flashOCRStatus(_ message: String) {
        withAnimation(.easeInOut(duration: 0.15)) {
            ocrStatusMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.easeInOut(duration: 0.2)) {
                if ocrStatusMessage == message {
                    ocrStatusMessage = nil
                }
            }
        }
    }

    private func loadFileThumbnailIfNeeded() async {
        guard item.cardKind == .file, let firstURL = item.fileURLs?.first else {
            fileThumbnail = nil
            loadedFileURL = nil
            return
        }
        if loadedFileURL == firstURL, fileThumbnail != nil { return }
        loadedFileURL = firstURL
        if let data = await MetadataEnrichmentService.generateFileThumbnailData(for: firstURL, maxDimension: 180) {
            fileThumbnail = NSImage(data: data)
        } else {
            fileThumbnail = nil
        }
    }

    private func fileSizeString(for url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else {
            return nil
        }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

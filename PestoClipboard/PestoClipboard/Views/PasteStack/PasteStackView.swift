import AppKit
import SwiftUI

// MARK: - Paste Stack View

struct PasteStackView: View {
    @ObservedObject var stackManager: PasteStackManager
    @ObservedObject var settings: SettingsManager

    let targetAppProvider: () -> NSRunningApplication?
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var pulseActive = false

    @MainActor
    init(
        stackManager: PasteStackManager? = nil,
        settings: SettingsManager? = nil,
        targetAppProvider: @escaping () -> NSRunningApplication? = { nil },
        onClose: @escaping () -> Void = {}
    ) {
        self.stackManager = stackManager ?? .shared
        self.settings = settings ?? .shared
        self.targetAppProvider = targetAppProvider
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            headerView

            Divider()
                .opacity(0.6)

            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .opacity(0.6)

            bottomControlsBar
        }
        .background(panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.40 : 0.18), radius: 18, x: 0, y: 10)
        .onAppear {
            startPulseIfNeeded()
        }
        .onChange(of: stackManager.isActive) { _, _ in
            startPulseIfNeeded()
        }
    }

    // MARK: - Surface

    @ViewBuilder
    private var panelBackground: some View {
        if settings.useTransparentBackground {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                (colorScheme == .dark
                    ? Color(red: 0.11, green: 0.11, blue: 0.13).opacity(0.68)
                    : Color.white.opacity(0.75))
            }
        } else {
            colorScheme == .dark
                ? Color(red: 0.13, green: 0.13, blue: 0.15)
                : Color(nsColor: .windowBackgroundColor)
        }
    }

    // MARK: - Header

    private var headerView: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#0A84FF") ?? .blue, Color(hex: "#5856D6") ?? .indigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 28, height: 28)

                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Paste Stack")
                        .font(.system(size: 13.5, weight: .semibold))

                    if !stackManager.items.isEmpty {
                        Text("\(stackManager.items.count)")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(Capsule())
                    }
                }

                statusBadge
            }

            Spacer()

            Button {
                stackManager.stopStack()
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Stop Paste Stack and close"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var statusBadge: some View {
        Button {
            stackManager.toggleStack()
        } label: {
            HStack(spacing: 5) {
                ZStack {
                    if stackManager.isActive {
                        Circle()
                            .fill(Color.green.opacity(0.35))
                            .frame(width: 11, height: 11)
                            .scaleEffect(pulseActive ? 1.35 : 0.8)
                            .opacity(pulseActive ? 0.15 : 0.7)
                    }

                    Circle()
                        .fill(stackManager.isActive ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 6.5, height: 6.5)
                }

                Text(stackManager.isActive ? String(localized: "Collecting copies") : String(localized: "Paused"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(stackManager.isActive ? Color.green : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .help(stackManager.isActive ? String(localized: "Click to pause collecting") : String(localized: "Click to resume collecting"))
    }

    // MARK: - Content

    @ViewBuilder
    private var contentArea: some View {
        if stackManager.items.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.tertiary)

                Text("Queue is empty")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("Copy items in any app to add them here in order for sequential pasting.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                if !stackManager.isActive {
                    Button {
                        stackManager.startStack()
                    } label: {
                        Label("Start Collecting", systemImage: "record.circle")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(Array(stackManager.items.enumerated()), id: \.element.id) { index, item in
                    PasteStackRowView(
                        item: item,
                        position: index + 1,
                        isNext: index == 0,
                        onDoubleClick: {
                            stackManager.pasteOutOfTurn(
                                item,
                                asPlainText: settings.plainTextMode,
                                targetApp: targetAppProvider()
                            )
                        },
                        onRemove: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                stackManager.removeItem(item)
                            }
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .onMove { source, destination in
                    stackManager.move(fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .padding(.vertical, 4)
        }
    }

    // MARK: - Bottom Controls Bar

    private var bottomControlsBar: some View {
        HStack(spacing: 8) {
            Button {
                stackManager.pasteNext(
                    asPlainText: settings.plainTextMode,
                    targetApp: targetAppProvider()
                )
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Paste Next")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            stackManager.items.isEmpty
                                ? Color.secondary.opacity(0.35)
                                : (Color(hex: "#0A84FF") ?? .accentColor)
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(stackManager.items.isEmpty)

            Menu {
                ForEach(PasteStackJoinSeparator.allCases) { sep in
                    Button {
                        stackManager.pasteAllJoined(
                            mode: sep,
                            asPlainText: settings.plainTextMode,
                            targetApp: targetAppProvider()
                        )
                    } label: {
                        Text(sep.displayName)
                    }
                }
            } label: {
                Text("Paste All")
                    .font(.system(size: 12, weight: .medium))
            } primaryAction: {
                stackManager.pasteAll(
                    asPlainText: settings.plainTextMode,
                    targetApp: targetAppProvider()
                )
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(stackManager.items.isEmpty)

            if stackManager.canUndo {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        stackManager.undo()
                    }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(String(localized: "Undo Last Removal or Paste"))
            }

            Spacer()

            Menu {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        stackManager.reverseOrder()
                    }
                } label: {
                    Label("Reverse Order", systemImage: "arrow.up.arrow.down")
                }
                .disabled(stackManager.items.count < 2)

                if stackManager.canUndo {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            stackManager.undo()
                        }
                    } label: {
                        Label("Undo Last", systemImage: "arrow.uturn.backward")
                    }
                }

                Divider()

                Toggle(isOn: $settings.plainTextMode) {
                    Label("Plain Text Mode", systemImage: "textformat")
                }

                Divider()

                Button(role: .destructive) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        stackManager.clear()
                    }
                } label: {
                    Label("Clear Stack", systemImage: "trash")
                }
                .disabled(stackManager.items.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(String(localized: "More Paste Stack actions"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func startPulseIfNeeded() {
        guard stackManager.isActive else {
            pulseActive = false
            return
        }
        pulseActive = false
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
            pulseActive = true
        }
    }
}

// MARK: - Paste Stack Row View

private struct PasteStackRowView: View {
    @ObservedObject var item: ClipboardItem
    let position: Int
    let isNext: Bool
    let onDoubleClick: () -> Void
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private var accentBarColor: Color {
        if let hex = item.categoryColorHex, let color = Color(hex: hex) {
            return color
        }
        return Color.secondary.opacity(0.32)
    }

    private var sourceIcon: NSImage? {
        SourceAppHelper.shared.icon(bundleID: item.sourceAppBundleID, bundlePath: item.sourceAppPath)
    }

    private var rowTitle: String {
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        switch item.cardKind {
        case .link:
            return item.linkTitle ?? item.urlHostDisplay ?? item.displayText
        case .color:
            return item.parsedColor?.hex ?? item.displayText
        case .image:
            return item.imageDimensionsText.map { "Image (\($0))" } ?? String(localized: "Image")
        case .file:
            return item.displayText
        case .text, .code:
            return item.displayText
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private var rowSubtitle: String? {
        switch item.cardKind {
        case .link:
            return item.urlHostDisplay
        case .color:
            return item.parsedColor?.rgbString
        case .image:
            return item.sourceAppName
        case .file:
            return item.fileURLs?.first?.deletingLastPathComponent().lastPathComponent
        case .text, .code:
            if item.customTitle != nil {
                return item.displayText.replacingOccurrences(of: "\n", with: " ").truncated(to: 60)
            }
            return item.sourceAppName
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accentBarColor)
                .frame(width: 4, height: 34)

            leadingPreview

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if isNext {
                        Text("NEXT")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
                    } else {
                        Text("\(position)")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }

                    Text(rowTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                if let rowSubtitle, !rowSubtitle.isEmpty {
                    Text(rowSubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if isHovering {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Remove from stack"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isHovering
                        ? Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07)
                        : Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isNext ? Color.accentColor.opacity(0.45) : Color.clear,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .onTapGesture(count: 2) {
            onDoubleClick()
        }
        .help(String(localized: "Double-click to paste immediately, or drag to reorder"))
    }

    @ViewBuilder
    private var leadingPreview: some View {
        if item.cardKind == .image, let thumb = item.thumbnailImage ?? item.fullImage {
            Image(nsImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else if item.cardKind == .color, let parsed = item.parsedColor {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(parsed.swiftUIColor)
                .frame(width: 24, height: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                )
        } else if let sourceIcon {
            Image(nsImage: sourceIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            Image(systemName: item.cardKind.systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(accentBarColor)
                .frame(width: 22, height: 22)
        }
    }
}

import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesView: View {
    @State private var selectedTab: PreferenceTab = .general
    @ObservedObject private var updater = UpdateManager.shared

    enum PreferenceTab: String, CaseIterable {
        case general = "General"
        case shortcuts = "Shortcuts"
        case pinboards = "Pinboards"
        case rulesAndPrivacy = "Rules & Privacy"
        case storage = "Storage"

        var icon: String {
            switch self {
            case .general: return "gearshape.fill"
            case .shortcuts: return "keyboard.fill"
            case .pinboards: return "pin.fill"
            case .rulesAndPrivacy: return "lock.shield.fill"
            case .storage: return "internaldrive.fill"
            }
        }

        var localizedName: String {
            switch self {
            case .general: return String(localized: "General")
            case .shortcuts: return String(localized: "Shortcuts")
            case .pinboards: return String(localized: "Pinboards")
            case .rulesAndPrivacy: return String(localized: "Rules & Privacy")
            case .storage: return String(localized: "Storage")
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // Custom native-styled sidebar (avoids NSOutlineView selection vibrancy glitches)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 9) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text("Pasto")
                                .font(.system(size: 13.5, weight: .bold))
                            Text("v\(updater.currentVersionString)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        if let update = updater.availableUpdate {
                            Text("v\(update.version.raw) available")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: "#0A84FF") ?? .accentColor)
                        } else {
                            Text("Visual Clipboard")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 10)

                ForEach(PreferenceTab.allCases, id: \.self) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isSelected ? .white : Color(hex: "#0A84FF") ?? .accentColor)
                                .frame(width: 22, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(
                                            isSelected
                                                ? (Color(hex: "#0A84FF") ?? .accentColor)
                                                : (Color(hex: "#0A84FF") ?? .accentColor).opacity(0.12)
                                        )
                                )

                            Text(tab.localizedName)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.primary.opacity(0.10) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
            .padding(12)
            .frame(width: 185)
            .background(Color(nsColor: .underPageBackgroundColor).opacity(0.45))

            Divider()

            // Detail view
            Group {
                switch selectedTab {
                case .general:
                    GeneralSettingsView()
                case .shortcuts:
                    ShortcutsSettingsView()
                case .pinboards:
                    PinboardsSettingsView(historyManager: .shared)
                case .rulesAndPrivacy:
                    RulesPrivacySettingsView()
                case .storage:
                    StorageSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 640, height: 480)
    }
}

// MARK: - 1. General Settings

struct GeneralSettingsView: View {
    @ObservedObject private var settings = SettingsManager.shared
    @ObservedObject private var mcpStatus = PastoMCPHTTPStatusStore.shared
    @ObservedObject private var updater = UpdateManager.shared
    @State private var cliInstallStatus: String?
    @State private var mcpCopyFeedback: String?
    @State private var portInputText: String = String(SettingsManager.shared.mcpHTTPPort)
    @State private var hasAccessibilityPermission = AccessibilityHelper.hasPermission
    private let permissionPollTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    private var cliSymlinkPath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/pasto")
    }

    private var isCLIInstalled: Bool {
        FileManager.default.fileExists(atPath: cliSymlinkPath)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSection(title: "Updates & Version") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text("Pasto v\(updater.currentVersionString)")
                                        .font(.system(size: 13.5, weight: .semibold))
                                    updateStatusBadge
                                }
                                updateSubtitleView
                            }

                            Spacer(minLength: 8)

                            if let update = updater.availableUpdate {
                                Button {
                                    updater.installAvailableUpdate()
                                } label: {
                                    Label("Update to v\(update.version.raw)", systemImage: "arrow.down.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(isUpdaterBusy)
                            }

                            Button {
                                updater.checkForUpdates(userInitiated: true)
                            } label: {
                                Text(updater.status == .checking ? "Checking…" : "Check for Updates")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isUpdaterBusy)
                        }

                        if case .downloading(_, let progress) = updater.status {
                            ProgressView(value: progress, total: 1.0)
                                .controlSize(.small)
                        }

                        SettingsToggle(
                            title: "Check for updates automatically",
                            subtitle: "Periodically check GitHub Releases for new signed versions of Pasto",
                            isOn: $settings.checkForUpdatesAutomatically
                        )
                    }
                }

                SettingsSection(title: "Startup") {
                    SettingsToggle(
                        title: "Launch at login",
                        subtitle: "Automatically start Pasto when you log in",
                        isOn: $settings.launchAtLogin
                    )
                    .onChange(of: settings.launchAtLogin) { _, newValue in
                        LaunchAtLoginManager.setLaunchAtLogin(newValue)
                    }
                }

                SettingsSection(title: "Behavior") {
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsToggle(
                            title: "Paste automatically",
                            subtitle: "Paste directly into the active app when activating or double-clicking a card",
                            isOn: $settings.pasteAutomatically
                        )

                        if hasAccessibilityPermission {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("macOS Accessibility Permission Granted")
                                        .font(.caption)
                                        .fontWeight(.semibold)
                                    Text("Pasto can paste directly into your active window on double-click or Return.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Button("Open Settings ↗") {
                                    PreferencesWindowController.shared.yieldLevelForExternalSystemWindow()
                                    AccessibilityHelper.openAccessibilitySettings()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(Color.green.opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                        .padding(.top, 1)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Accessibility Permission Required for Direct Paste")
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                        Text("1. Click \"Open Accessibility Settings\" below.\n2. Switch \"Pasto\" ON under Privacy & Security → Accessibility (if already ON from an older version, toggle it OFF and ON once).")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 4)
                                }

                                HStack(spacing: 8) {
                                    Button {
                                        PreferencesWindowController.shared.yieldLevelForExternalSystemWindow()
                                        AccessibilityHelper.requestPermission()
                                        AccessibilityHelper.openAccessibilitySettings()
                                    } label: {
                                        Label("Open Accessibility Settings", systemImage: "arrow.up.forward.app.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)

                                    Button("Step-by-Step Guide…") {
                                        AccessibilityPermissionGuideController.shared.showGuide()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(12)
                            .background(Color.orange.opacity(0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        SettingsToggle(
                            title: "Plain text mode",
                            subtitle: "Strip rich formatting when pasting text items",
                            isOn: $settings.plainTextMode
                        )

                        SettingsToggle(
                            title: "Sound effects",
                            subtitle: "Play subtle audio feedback when pasting items",
                            isOn: $settings.soundEffectsEnabled
                        )
                    }
                }

                SettingsSection(title: "Appearance") {
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsToggle(
                            title: "Transparent Liquid Glass drawer",
                            subtitle: "Use a translucent frosted glass shelf for the bottom drawer",
                            isOn: $settings.useTransparentBackground
                        )

                        SettingsToggle(
                            title: "Compact mode",
                            subtitle: "Show condensed cards to fit more items on screen",
                            isOn: $settings.compactMode
                        )

                        SettingsToggle(
                            title: "Compact menu bar popover",
                            subtitle: "Open a vertical list from the menu bar icon while keeping the bottom drawer on your shortcut",
                            isOn: $settings.menuBarClickOpensPopoverList
                        )
                    }
                }

                SettingsSection(title: "Command Line & MCP") {
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsToggle(
                            title: "MCP Streamable HTTP server",
                            subtitle: "Host one shared HTTP endpoint inside Pasto for all local and tunneled coding agents",
                            isOn: $settings.mcpHTTPServerEnabled
                        )

                        if settings.mcpHTTPServerEnabled {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(mcpStatus.isRunning ? Color.green : Color.orange)
                                        .frame(width: 8, height: 8)
                                    Text(
                                        mcpStatus.isRunning
                                            ? (mcpStatus.activeEndpoint ?? "http://127.0.0.1:\(settings.mcpHTTPPort)/mcp")
                                            : (mcpStatus.lastError ?? "Starting server…")
                                    )
                                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                                    .textSelection(.enabled)

                                    Spacer()

                                    Text("Port:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    TextField("19845", text: $portInputText)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12, design: .monospaced))
                                        .frame(width: 68)
                                        .onSubmit {
                                            applyMCPPortInput()
                                        }
                                }

                                SettingsToggle(
                                    title: "Allow LAN & Tailscale connections (0.0.0.0)",
                                    subtitle: "Let remote machines on your private network or Tailscale connect directly without SSH port forwarding",
                                    isOn: $settings.mcpHTTPAllowRemote
                                )

                                HStack(spacing: 8) {
                                    let endpoint = mcpStatus.activeEndpoint ?? "http://127.0.0.1:\(settings.mcpHTTPPort)/mcp"
                                    Button("Copy URL") {
                                        copyConfigSnippet(endpoint, label: "Copied URL")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button("Copy Claude / MCP JSON") {
                                        let snippet = """
                                        {
                                          "mcpServers": {
                                            "pasto": {
                                              "type": "http",
                                              "url": "\(endpoint)"
                                            }
                                          }
                                        }
                                        """
                                        copyConfigSnippet(snippet, label: "Copied MCP JSON")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button("Copy Codex TOML") {
                                        let snippet = """
                                        [mcp_servers.pasto]
                                        url = "\(endpoint)"
                                        """
                                        copyConfigSnippet(snippet, label: "Copied Codex TOML")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    if let mcpCopyFeedback {
                                        Text(mcpCopyFeedback)
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                            .padding(12)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                            )
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Button {
                                installCLISymlink()
                            } label: {
                                HStack {
                                    Image(systemName: "terminal.fill")
                                    Text(isCLIInstalled ? "Reinstall 'pasto' CLI" : "Install 'pasto' CLI")
                                }
                            }
                            .buttonStyle(.bordered)

                            if let cliInstallStatus {
                                Text(cliInstallStatus)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if isCLIInstalled {
                                Label("Installed at ~/.local/bin/pasto", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        }

                        Text("Use `pasto` in terminal pipelines or point local & remote agents to Pasto's Streamable HTTP MCP endpoint.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsSection(title: "Setup") {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            NSApp.keyWindow?.close()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                OnboardingWindowController.shared.showOnboarding()
                            }
                        } label: {
                            HStack {
                                Image(systemName: "wand.and.stars")
                                Text("Run Setup Wizard")
                            }
                        }
                        .buttonStyle(.bordered)

                        Text("Re-run the initial setup wizard to configure hotkeys and auto-paste.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            hasAccessibilityPermission = AccessibilityHelper.hasPermission
            portInputText = String(settings.mcpHTTPPort)
            if updater.lastCheckedAt == nil && settings.checkForUpdatesAutomatically {
                updater.checkForUpdates(userInitiated: false)
            }
        }
        .onReceive(permissionPollTimer) { _ in
            let current = AccessibilityHelper.hasPermission
            if current != hasAccessibilityPermission {
                hasAccessibilityPermission = current
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasAccessibilityPermission = AccessibilityHelper.hasPermission
        }
    }

    private var isUpdaterBusy: Bool {
        switch updater.status {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    private var updateStatusBadge: some View {
        switch updater.status {
        case .upToDate:
            Text("Up to Date")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.green.opacity(0.14)))
        case .updateAvailable(let update):
            Text("v\(update.version.raw) Available")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color(hex: "#0A84FF") ?? .accentColor))
        case .checking:
            ProgressView().controlSize(.mini)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var updateSubtitleView: some View {
        switch updater.status {
        case .idle:
            Text("Signed & notarized Universal macOS build (build \(updater.currentBuildString))")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .checking:
            Text("Checking GitHub Releases for updates…")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .upToDate:
            Text("You're running the latest release of Pasto.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .updateAvailable(let update):
            HStack(spacing: 8) {
                Text("Pasto v\(update.version.raw) is ready to download and install.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Release Notes ↗") {
                    PreferencesWindowController.shared.yieldLevelForExternalSystemWindow()
                    NSWorkspace.shared.open(update.htmlURL)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        case .downloading(let update, _):
            Text("Downloading Pasto v\(update.version.raw)…")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .installing(let update):
            Text("Verifying signature & restarting into Pasto v\(update.version.raw)…")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .error(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private func applyMCPPortInput() {
        let trimmed = portInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed), (1024...65535).contains(parsed) {
            settings.mcpHTTPPort = parsed
            portInputText = String(parsed)
        } else {
            portInputText = String(settings.mcpHTTPPort)
        }
    }

    private func copyConfigSnippet(_ text: String, label: String) {
        PasteHelper.writePlainText(text, to: NSPasteboard.general)
        mcpCopyFeedback = label
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if mcpCopyFeedback == label {
                mcpCopyFeedback = nil
            }
        }
    }

    private func installCLISymlink() {
        let helperURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/pasto-cli")
        guard FileManager.default.isExecutableFile(atPath: helperURL.path) else {
            cliInstallStatus = "Bundled helper not found"
            return
        }
        let binDir = (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin")
        do {
            try FileManager.default.createDirectory(atPath: binDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: cliSymlinkPath) {
                try FileManager.default.removeItem(atPath: cliSymlinkPath)
            }
            try FileManager.default.createSymbolicLink(atPath: cliSymlinkPath, withDestinationPath: helperURL.path)
            cliInstallStatus = "Installed at ~/.local/bin/pasto"
        } catch {
            cliInstallStatus = "Failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - 2. Shortcuts Settings

struct ShortcutsSettingsView: View {
    @ObservedObject private var settings = SettingsManager.shared

    private struct BuiltInShortcut: Identifiable {
        let id = UUID()
        let keys: String
        let description: String
    }

    private let builtInShortcuts: [BuiltInShortcut] = [
        BuiltInShortcut(keys: "⌘1–9", description: String(localized: "Quick Paste card 1–9")),
        BuiltInShortcut(keys: "Space", description: String(localized: "Quick Look preview")),
        BuiltInShortcut(keys: "⌘F", description: String(localized: "Power Search & filters")),
        BuiltInShortcut(keys: "⌘[ / ⌘]", description: String(localized: "Switch Pinboards")),
        BuiltInShortcut(keys: "⌘N", description: String(localized: "New Text Item")),
        BuiltInShortcut(keys: "⌘E", description: String(localized: "Edit selected item")),
        BuiltInShortcut(keys: "⌘R", description: String(localized: "Rename selected item")),
        BuiltInShortcut(keys: "⇧↩", description: String(localized: "Paste as Plain Text"))
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSection(title: "Global Shortcuts") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Open Clipboard Drawer")
                            Spacer()
                            KeyboardShortcuts.Recorder(for: .openHistory)
                        }

                        HStack {
                            Text("Open Paste Stack")
                            Spacer()
                            KeyboardShortcuts.Recorder(for: .openPasteStack)
                        }

                        Divider()
                            .padding(.vertical, 2)

                        SettingsToggle(
                            title: "Unformatted Paste shortcut",
                            subtitle: "Strip formatting from the current clipboard item and paste plain text anywhere",
                            isOn: $settings.plainTextPasteShortcutEnabled
                        )

                        if settings.plainTextPasteShortcutEnabled {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Paste Unformatted (Plain Text)")
                                    Spacer()
                                    KeyboardShortcuts.Recorder(for: .pastePlainText)
                                }

                                HStack(spacing: 8) {
                                    Button {
                                        KeyboardShortcuts.setShortcut(.init(.v, modifiers: [.command, .option]), for: .openHistory)
                                        KeyboardShortcuts.setShortcut(.init(.v, modifiers: [.command, .shift]), for: .pastePlainText)
                                    } label: {
                                        Label("Use ⇧⌘V for Unformatted Paste (Drawer → ⌥⌘V)", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Spacer()
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        Divider()
                            .padding(.vertical, 2)

                        SettingsToggle(
                            title: "Cycle through Pinboards when pressing shortcut repeatedly",
                            subtitle: "Pressing the Clipboard Drawer shortcut while open advances to the next Pinboard",
                            isOn: $settings.cyclePinboardsOnRepeatShortcut
                        )
                    }
                }

                SettingsSection(title: "Built-in Paste Shortcuts") {
                    VStack(spacing: 0) {
                        ForEach(Array(builtInShortcuts.enumerated()), id: \.element.id) { index, entry in
                            HStack {
                                Text(entry.description)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.primary)

                                Spacer()

                                Text(entry.keys)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.07))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)

                            if index < builtInShortcuts.count - 1 {
                                Divider()
                                    .padding(.leading, 12)
                            }
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                }

                Spacer()
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - 3. Pinboards Settings

struct PinboardsSettingsView: View {
    @ObservedObject var historyManager: ClipboardHistoryManager

    @State private var newPinboardName: String = ""
    @State private var newPinboardColor: PinboardColor = .blue
    @State private var editingPinboardID: UUID?
    @State private var editingPinboardName: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsSection(title: "Create Pinboard") {
                    HStack(spacing: 10) {
                        Menu {
                            ForEach(PinboardColor.allCases) { color in
                                Button {
                                    newPinboardColor = color
                                } label: {
                                    HStack {
                                        Text(color.displayName)
                                        if color == newPinboardColor {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Circle()
                                .fill(newPinboardColor.color)
                                .frame(width: 14, height: 14)
                                .padding(5)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help(String(localized: "Choose Pinboard color"))

                        TextField(String(localized: "New pinboard name"), text: $newPinboardName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                addPinboard()
                            }

                        Button {
                            addPinboard()
                        } label: {
                            Label("Add Pinboard", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(newPinboardName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                SettingsSection(title: "Your Pinboards") {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(spacing: 0) {
                            if historyManager.pinboards.isEmpty {
                                HStack {
                                    Spacer()
                                    VStack(spacing: 8) {
                                        Image(systemName: "pin.slash")
                                            .font(.system(size: 28))
                                            .foregroundStyle(.tertiary)
                                        Text("No Pinboards yet")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                        Text("Create a Pinboard above to organize favorite snippets, links, and templates.")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 28)
                                    Spacer()
                                }
                            } else {
                                ForEach(Array(historyManager.pinboards.enumerated()), id: \.element.id) { index, board in
                                    pinboardRow(board: board, index: index, total: historyManager.pinboards.count)

                                    if index < historyManager.pinboards.count - 1 {
                                        Divider()
                                            .padding(.leading, 12)
                                    }
                                }
                            }
                        }
                        .background(Color(nsColor: .controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                        )

                        Text("Deleting a Pinboard removes the board tab while keeping all items safely in your Clipboard history.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer()
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func pinboardRow(board: Pinboard, index: Int, total: Int) -> some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(PinboardColor.allCases) { color in
                    Button {
                        historyManager.updatePinboardColor(board, colorHex: color.rawValue)
                    } label: {
                        HStack {
                            Text(color.displayName)
                            if board.pinboardColor == color {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Circle()
                    .fill(board.swiftUIColor)
                    .frame(width: 12, height: 12)
                    .padding(4)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(String(localized: "Change Pinboard color"))

            if editingPinboardID == board.id {
                TextField(String(localized: "Pinboard name"), text: $editingPinboardName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        commitRename(for: board)
                    }

                Button {
                    commitRename(for: board)
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)

                Button {
                    editingPinboardID = nil
                } label: {
                    Image(systemName: "xmark.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Text(board.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                Text("\(board.itemCount)")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())

                Spacer()

                Button {
                    editingPinboardID = board.id
                    editingPinboardName = board.name
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Rename Pinboard"))

                Button {
                    historyManager.movePinboard(from: index, to: index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .help(String(localized: "Move up"))

                Button {
                    historyManager.movePinboard(from: index, to: index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .disabled(index >= total - 1)
                .help(String(localized: "Move down"))

                Button(role: .destructive) {
                    if editingPinboardID == board.id {
                        editingPinboardID = nil
                    }
                    historyManager.deletePinboard(board)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Delete Pinboard"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func addPinboard() {
        let trimmed = newPinboardName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        historyManager.createPinboard(name: trimmed, colorHex: newPinboardColor.rawValue)
        newPinboardName = ""
    }

    private func commitRename(for board: Pinboard) {
        let trimmed = editingPinboardName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            historyManager.renamePinboard(board, newName: trimmed)
        }
        editingPinboardID = nil
    }
}

// MARK: - 4. Rules & Privacy Settings

struct RulesPrivacySettingsView: View {
    @ObservedObject private var settings = SettingsManager.shared
    @State private var showingAppPicker = false
    @State private var selectedApp: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSection(title: "Screen Sharing Privacy") {
                    SettingsToggle(
                        title: "Show during screen sharing",
                        subtitle: "Turn off to automatically hide the clipboard drawer, Quick Look, and Paste Stack from screen recordings and video calls",
                        isOn: $settings.showDuringScreenSharing
                    )
                }

                SettingsSection(title: "Sensitive Sources") {
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsToggle(
                            title: "Ignore password managers",
                            subtitle: "Skip items copied from 1Password, Bitwarden, LastPass, and other password managers",
                            isOn: $settings.ignorePasswordManagers
                        )

                        SettingsToggle(
                            title: "Ignore Universal Clipboard",
                            subtitle: "Skip items copied on other Macs or iOS devices via Universal Clipboard",
                            isOn: $settings.ignoreRemoteClipboard
                        )
                    }
                }

                SettingsSection(title: "Content Types") {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsCheckbox(title: "Text", icon: "doc.text.fill", isOn: $settings.captureText)
                        SettingsCheckbox(title: "Images", icon: "photo.fill", isOn: $settings.captureImages)
                        SettingsCheckbox(title: "Files", icon: "folder.fill", isOn: $settings.captureFiles)
                    }
                }

                SettingsSection(title: "Ignored Applications") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Clipboard content from these applications will not be captured.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        VStack(spacing: 0) {
                            if settings.ignoredApps.isEmpty {
                                HStack {
                                    Spacer()
                                    VStack(spacing: 8) {
                                        Image(systemName: "app.dashed")
                                            .font(.system(size: 30))
                                            .foregroundStyle(.tertiary)
                                        Text("No ignored applications")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 28)
                                    Spacer()
                                }
                            } else {
                                ForEach(settings.ignoredApps, id: \.self) { app in
                                    AppRow(path: app, isSelected: selectedApp == app)
                                        .onTapGesture {
                                            selectedApp = selectedApp == app ? nil : app
                                        }
                                }
                                Spacer()
                            }
                        }
                        .frame(minHeight: 110, alignment: .top)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                        )

                        HStack(spacing: 8) {
                            Button {
                                showingAppPicker = true
                            } label: {
                                Image(systemName: "plus")
                            }
                            .buttonStyle(.bordered)

                            Button {
                                if let selected = selectedApp {
                                    settings.ignoredApps.removeAll { $0 == selected }
                                    selectedApp = nil
                                }
                            } label: {
                                Image(systemName: "minus")
                            }
                            .buttonStyle(.bordered)
                            .disabled(selectedApp == nil)

                            Spacer()
                        }
                    }
                }

                Spacer()
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .fileImporter(
            isPresented: $showingAppPicker,
            allowedContentTypes: [.application],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                if !settings.ignoredApps.contains(url.path) {
                    settings.ignoredApps.append(url.path)
                }
            }
        }
    }
}

struct AppRow: View {
    let path: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 24, height: 24)

            Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                .lineLimit(1)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
        .contentShape(Rectangle())
    }
}

// MARK: - 5. Storage Settings

struct StorageSettingsView: View {
    @ObservedObject private var settings = SettingsManager.shared
    @State private var showingClearConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSection(title: "History Capacity") {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Maximum items:")
                                    .frame(width: 120, alignment: .leading)

                                TextField("", value: $settings.historyLimit, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 80)

                                SnappingStepper(
                                    value: $settings.historyLimit,
                                    range: Constants.historyLimitRange,
                                    step: Constants.historyLimitStep
                                )

                                Text("items")
                                    .foregroundStyle(.secondary)

                                Spacer()
                            }

                            Text("Reducing this limit will delete older unpinned items immediately.")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }

                        HStack {
                            Text("Sort order:")
                                .frame(width: 120, alignment: .leading)

                            Picker("", selection: $settings.sortOrder) {
                                ForEach(SettingsManager.SortOrder.allCases, id: \.self) { order in
                                    Text(order.localizedName).tag(order)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 180)

                            Spacer()
                        }
                    }
                }

                SettingsSection(title: "Auto-Delete") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Delete items after:")
                                .frame(width: 120, alignment: .leading)

                            Picker("", selection: $settings.autoDeleteInterval) {
                                ForEach(SettingsManager.AutoDeleteInterval.allCases, id: \.self) { interval in
                                    Text(interval.localizedName).tag(interval)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 180)

                            Spacer()
                        }

                        Text("Pinned items in Pinboards are never automatically deleted.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                SettingsSection(title: "Danger Zone") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Clearing history cannot be undone.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Button(role: .destructive) {
                            showingClearConfirmation = true
                        } label: {
                            HStack {
                                Image(systemName: "trash.fill")
                                Text("Clear History")
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Spacer()
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .confirmationDialog("Clear History", isPresented: $showingClearConfirmation) {
            Button("Clear History (Keep Pinned)", role: .destructive) {
                settings.clearHistory(includeStarred: false)
            }
            Button("Clear Everything (Including Pinned)", role: .destructive) {
                settings.clearHistory(includeStarred: true)
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Are you sure you want to clear your clipboard history?")
        }
    }
}

// MARK: - Reusable Components

struct SettingsSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)

            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsToggle: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .frame(maxWidth: .infinity)
    }
}

struct SettingsCheckbox: View {
    let title: LocalizedStringKey
    let icon: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    PreferencesView()
}

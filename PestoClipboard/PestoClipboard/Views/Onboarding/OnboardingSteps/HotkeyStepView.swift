import KeyboardShortcuts
import SwiftUI

struct HotkeyStepView: View {
    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill((Color(hex: "#0A84FF") ?? .accentColor).opacity(0.14))
                    .frame(width: 64, height: 64)
                Image(systemName: "keyboard.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Color(hex: "#0A84FF") ?? .accentColor)
            }

            VStack(spacing: 6) {
                Text("Set Your Shortcuts")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("Summon the bottom Paste drawer or start a Paste Stack from anywhere on your Mac.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            VStack(spacing: 12) {
                shortcutCard(
                    title: String(localized: "Open Clipboard Drawer"),
                    subtitle: String(localized: "Default: ⇧⌘V"),
                    shortcutName: .openHistory
                )

                shortcutCard(
                    title: String(localized: "Open Paste Stack"),
                    subtitle: String(localized: "Default: ⇧⌘C"),
                    shortcutName: .openPasteStack
                )
            }

            // Quick keyboard tips strip
            HStack(spacing: 12) {
                tipPill(keys: "⌘1–9", label: String(localized: "Quick Paste"))
                tipPill(keys: "Space", label: String(localized: "Quick Look"))
                tipPill(keys: "⌘F", label: String(localized: "Power Search"))
            }
            .padding(.top, 4)
        }
        .padding(28)
    }

    private func shortcutCard(
        title: String,
        subtitle: String,
        shortcutName: KeyboardShortcuts.Name
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            KeyboardShortcuts.Recorder(for: shortcutName)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
        )
    }

    private func tipPill(keys: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    HotkeyStepView()
        .frame(width: 480, height: 440)
}

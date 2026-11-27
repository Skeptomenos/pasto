import SwiftUI

struct WelcomeStepView: View {
    var body: some View {
        VStack(spacing: 18) {
            // Mini Paste Bottom Drawer visual preview
            miniDrawerPreview
                .padding(.top, 4)

            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 56, height: 56)
                    .shadow(color: Color.black.opacity(0.16), radius: 8, x: 0, y: 3)

                Text("Welcome to Pasto")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("A visual clipboard manager with Pinboards, Power Search, and Paste Stack — right at the bottom of your screen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            VStack(alignment: .leading, spacing: 11) {
                FeatureRow(
                    icon: "rectangle.bottomhalf.inset.filled",
                    tint: Color(hex: "#0A84FF") ?? .blue,
                    title: String(localized: "Bottom Paste Drawer"),
                    subtitle: String(localized: "Visual cards color-coded by app for links, text, code, images, colors, and files")
                )
                FeatureRow(
                    icon: "pin.fill",
                    tint: Color(hex: "#FF453A") ?? .red,
                    title: String(localized: "Pinboards"),
                    subtitle: String(localized: "Organize templates, snippets, and favorite links into color-coded boards")
                )
                FeatureRow(
                    icon: "magnifyingglass",
                    tint: Color(hex: "#FF9F0A") ?? .orange,
                    title: String(localized: "Power Search & Quick Look"),
                    subtitle: String(localized: "Filter by type, app, or date — press Space on any card for a rich preview")
                )
                FeatureRow(
                    icon: "square.stack.3d.up.fill",
                    tint: Color(hex: "#5856D6") ?? .indigo,
                    title: String(localized: "Paste Stack"),
                    subtitle: String(localized: "Copy multiple items in sequence and paste them one by one with ⇧⌘C")
                )
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
    }

    private var miniDrawerPreview: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("Clipboard")
                    .font(.system(size: 8.5, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.11))
                    .clipShape(Capsule())

                HStack(spacing: 3) {
                    Circle().fill(PinboardColor.red.color).frame(width: 5, height: 5)
                    Text("Links").font(.system(size: 8)).foregroundStyle(.secondary)
                }

                HStack(spacing: 3) {
                    Circle().fill(PinboardColor.blue.color).frame(width: 5, height: 5)
                    Text("Snippets").font(.system(size: 8)).foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(.horizontal, 10)

            HStack(spacing: 7) {
                miniCard(headerHex: "#0A84FF", title: "Link", icon: "safari", lines: ["pasteapp.io", "Visual Clipboard"])
                miniCard(headerHex: "#EEB516", title: "Text", icon: "doc.text", lines: ["Meeting notes", "for Q4 launch"])
                miniCard(headerHex: "#F23B3B", title: "Image", icon: "photo", lines: ["1440 × 1200", "Screenshot"])
                miniCard(headerHex: "#5856D6", title: "Color", icon: "paintpalette", lines: ["#5856D6", "rgb(88, 86, 214)"])
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
    }

    private func miniCard(headerHex: String, title: String, icon: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(Color(hex: headerHex) ?? .accentColor)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(.system(size: 7.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }
}

struct FeatureRow: View {
    let icon: String
    var tint: Color = .accentColor
    let title: String
    var subtitle: String? = nil

    init(icon: String, text: String) {
        self.icon = icon
        self.tint = .accentColor
        self.title = text
        self.subtitle = nil
    }

    init(icon: String, tint: Color, title: String, subtitle: String) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.14))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

#Preview {
    WelcomeStepView()
        .frame(width: 480, height: 460)
}

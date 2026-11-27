import SwiftUI

struct AutoPasteStepView: View {
    @Binding var pasteAutomatically: Bool
    @Binding var launchAtLogin: Bool
    @ObservedObject private var settings = SettingsManager.shared
    @State private var hasAccessibilityPermission = AccessibilityHelper.hasPermission
    @State private var permissionCheckTimer: Timer?

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill((Color(hex: "#30D158") ?? .green).opacity(0.14))
                    .frame(width: 60, height: 60)
                Image(systemName: "sparkles")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color(hex: "#30D158") ?? .green)
            }

            VStack(spacing: 6) {
                Text("Final Touches")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("Tune how the Paste drawer, Paste Stack, and privacy controls work for you.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            VStack(spacing: 10) {
                // Launch at Login toggle
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Launch at login")
                            .font(.system(size: 13, weight: .medium))
                        Text("Keep your clipboard history and Pinboards ready automatically")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                )
                .onChange(of: launchAtLogin) { _, newValue in
                    LaunchAtLoginManager.setLaunchAtLogin(newValue)
                }

                // Auto-paste toggle
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Paste directly into active app")
                            .font(.system(size: 13, weight: .medium))
                        Text("Immediately paste cards and Paste Stack items on selection")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Toggle("", isOn: $pasteAutomatically)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                )
                .onChange(of: pasteAutomatically) { _, newValue in
                    if newValue && !hasAccessibilityPermission {
                        AccessibilityHelper.requestPermission()
                        startPermissionPolling()
                    } else {
                        stopPermissionPolling()
                    }
                }

                // Screen sharing privacy toggle
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Hide during screen sharing")
                            .font(.system(size: 13, weight: .medium))
                        Text("Keep your clipboard drawer private on video calls and recordings")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Toggle("", isOn: Binding(
                        get: { !settings.showDuringScreenSharing },
                        set: { settings.showDuringScreenSharing = !$0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                )

                if pasteAutomatically && !hasAccessibilityPermission {
                    Button {
                        AccessibilityHelper.requestPermission()
                        AccessibilityHelper.openAccessibilitySettings()
                        startPermissionPolling()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Accessibility permission required for direct paste")
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(.primary)
                                Text("Click to open System Settings → Privacy & Security → Accessibility")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.forward.square")
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .onAppear {
            hasAccessibilityPermission = AccessibilityHelper.hasPermission
            if pasteAutomatically && !hasAccessibilityPermission {
                startPermissionPolling()
            }
        }
        .onDisappear {
            stopPermissionPolling()
        }
    }

    private func startPermissionPolling() {
        stopPermissionPolling()
        permissionCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                let newPermission = AccessibilityHelper.hasPermission
                if newPermission != hasAccessibilityPermission {
                    hasAccessibilityPermission = newPermission
                    if newPermission {
                        stopPermissionPolling()
                    }
                }
            }
        }
    }

    private func stopPermissionPolling() {
        permissionCheckTimer?.invalidate()
        permissionCheckTimer = nil
    }
}

#Preview {
    AutoPasteStepView(pasteAutomatically: .constant(true), launchAtLogin: .constant(false))
        .frame(width: 480, height: 460)
}

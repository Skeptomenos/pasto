import AppKit
import Combine
import CryptoKit
import Foundation
import SwiftUI

// MARK: - Semantic Version

public struct SemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let raw: String
    public let numbers: [Int]
    public let isPrerelease: Bool

    public nonisolated init?(_ versionString: String) {
        let trimmed = versionString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withoutV: String
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            withoutV = String(trimmed.dropFirst())
        } else {
            withoutV = trimmed
        }

        let plusParts = withoutV.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        let beforeBuild = String(plusParts[0])
        let dashParts = beforeBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = String(dashParts[0])
        self.isPrerelease = dashParts.count > 1 && !dashParts[1].isEmpty

        let rawComponents = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !rawComponents.isEmpty else { return nil }

        var parsed: [Int] = []
        for comp in rawComponents {
            guard let n = Int(comp), n >= 0 else { return nil }
            parsed.append(n)
        }

        self.raw = core
        self.numbers = parsed
    }

    public nonisolated var description: String {
        raw
    }

    public nonisolated static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        compareComponents(lhs.numbers, rhs.numbers) == .orderedSame && lhs.isPrerelease == rhs.isPrerelease
    }

    public nonisolated static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let cmp = compareComponents(lhs.numbers, rhs.numbers)
        if cmp != .orderedSame {
            return cmp == .orderedAscending
        }
        // 0.5.5-beta < 0.5.5
        if lhs.isPrerelease != rhs.isPrerelease {
            return lhs.isPrerelease
        }
        return false
    }

    private nonisolated static func compareComponents(_ a: [Int], _ b: [Int]) -> ComparisonResult {
        let count = max(a.count, b.count)
        for idx in 0..<count {
            let lv = idx < a.count ? a[idx] : 0
            let rv = idx < b.count ? b[idx] : 0
            if lv < rv { return .orderedAscending }
            if lv > rv { return .orderedDescending }
        }
        return .orderedSame
    }
}

// MARK: - GitHub Release Models

public struct AvailableUpdate: Equatable, Sendable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let releaseNotes: String
    public let htmlURL: URL
    public let dmgDownloadURL: URL?
    public let dmgAssetName: String?
    public let dmgSizeBytes: Int64?
    public let sha256Hex: String?
}

struct GitHubReleasePayload: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name: String
        let browser_download_url: String
        let size: Int64?
        let digest: String?
    }

    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let draft: Bool?
    let prerelease: Bool?
    let assets: [Asset]?
}

// MARK: - Update Manager

@MainActor
public final class UpdateManager: ObservableObject {
    public static let shared = UpdateManager()
    public nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/Skeptomenos/pasto/releases/latest")!
    public nonisolated static let releasesPageURL = URL(string: "https://github.com/Skeptomenos/pasto/releases/latest")!

    public enum Status: Equatable {
        case idle
        case checking
        case upToDate(checkedAt: Date)
        case updateAvailable(AvailableUpdate)
        case downloading(AvailableUpdate, progress: Double)
        case installing(AvailableUpdate)
        case error(String)
    }

    @Published public private(set) var status: Status = .idle
    @Published public private(set) var availableUpdate: AvailableUpdate?
    @Published public private(set) var lastCheckedAt: Date?

    private var periodicTimer: Timer?
    private var activeCheckTask: Task<Void, Never>?

    public var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.5.6"
    }

    public var currentBuildString: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    public var currentVersion: SemanticVersion {
        SemanticVersion(currentVersionString) ?? SemanticVersion("0.0.0")!
    }

    private init() {}

    // MARK: - Automatic Background Scheduling

    public func startAutomaticChecksIfEnabled() {
        periodicTimer?.invalidate()
        periodicTimer = nil

        guard SettingsManager.shared.checkForUpdatesAutomatically else { return }

        // Silent check 4 seconds after launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            guard let self, SettingsManager.shared.checkForUpdatesAutomatically else { return }
            self.checkForUpdates(userInitiated: false)
        }

        // Re-check every 6 hours while running
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, SettingsManager.shared.checkForUpdatesAutomatically else { return }
                self.checkForUpdates(userInitiated: false)
            }
        }
    }

    public func stopAutomaticChecks() {
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    // MARK: - Evaluation Logic (Pure & Unit-Testable)

    nonisolated static func evaluateReleasePayload(
        data: Data,
        currentVersion: SemanticVersion
    ) throws -> AvailableUpdate? {
        let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        if payload.draft == true || payload.prerelease == true {
            return nil
        }
        guard let remoteVersion = SemanticVersion(payload.tag_name),
              !remoteVersion.isPrerelease,
              remoteVersion > currentVersion,
              let pageURL = URL(string: payload.html_url) else {
            return nil
        }

        let dmgAsset = payload.assets?.first { $0.name.lowercased().hasSuffix(".dmg") }
        let downloadURL = dmgAsset.flatMap { URL(string: $0.browser_download_url) }

        var parsedSHA: String?
        if let digest = dmgAsset?.digest?.trimmingCharacters(in: .whitespacesAndNewlines),
           digest.lowercased().hasPrefix("sha256:") {
            parsedSHA = String(digest.dropFirst("sha256:".count)).lowercased()
        }

        return AvailableUpdate(
            version: remoteVersion,
            tagName: payload.tag_name,
            title: payload.name ?? "Pasto v\(remoteVersion.raw)",
            releaseNotes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            htmlURL: pageURL,
            dmgDownloadURL: downloadURL,
            dmgAssetName: dmgAsset?.name,
            dmgSizeBytes: dmgAsset?.size,
            sha256Hex: parsedSHA
        )
    }

    // MARK: - Live Check Against GitHub Releases

    public func checkForUpdates(userInitiated: Bool = true) {
        switch status {
        case .checking, .downloading, .installing:
            return
        default:
            break
        }

        status = .checking
        let installedVersion = currentVersion

        activeCheckTask?.cancel()
        activeCheckTask = Task { [weak self] in
            guard let self else { return }
            do {
                var request = URLRequest(url: Self.latestReleaseAPIURL)
                request.timeoutInterval = 15
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("Pasto/\(installedVersion.raw)", forHTTPHeaderField: "User-Agent")

                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }

                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(
                        domain: "PastoUpdate",
                        code: http.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "GitHub API returned HTTP \(http.statusCode)"]
                    )
                }

                let checkedDate = Date()
                self.lastCheckedAt = checkedDate

                if let update = try Self.evaluateReleasePayload(data: data, currentVersion: installedVersion) {
                    self.availableUpdate = update
                    self.status = .updateAvailable(update)
                } else {
                    self.availableUpdate = nil
                    self.status = .upToDate(checkedAt: checkedDate)
                }
            } catch {
                guard !Task.isCancelled else { return }
                if userInitiated {
                    self.status = .error("Update check failed: \(error.localizedDescription)")
                } else if let existing = self.availableUpdate {
                    self.status = .updateAvailable(existing)
                } else {
                    self.status = .idle
                }
            }
        }
    }

    // MARK: - 1-Click Verified Download, Atomic Swap & Relaunch

    public func installAvailableUpdate() {
        guard let update = availableUpdate else { return }
        guard let dmgURL = update.dmgDownloadURL else {
            NSWorkspace.shared.open(update.htmlURL)
            return
        }

        let targetAppURL = Bundle.main.bundleURL
        let parentDir = targetAppURL.deletingLastPathComponent().path
        guard targetAppURL.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: parentDir) else {
            // Running outside a writable .app folder — open the DMG download directly in browser
            NSWorkspace.shared.open(dmgURL)
            return
        }

        status = .downloading(update, progress: 0.05)

        Task { [weak self] in
            guard let self else { return }
            do {
                let workDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                    .appendingPathComponent("pasto-update-\(UUID().uuidString.prefix(8))", isDirectory: true)
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

                let dmgFileURL = workDir.appendingPathComponent(update.dmgAssetName ?? "Pasto-\(update.version.raw).dmg")

                var downloadReq = URLRequest(url: dmgURL)
                downloadReq.timeoutInterval = 120
                downloadReq.setValue("Pasto/\(self.currentVersion.raw)", forHTTPHeaderField: "User-Agent")

                let (tempDownloadedURL, response) = try await URLSession.shared.download(for: downloadReq)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(
                        domain: "PastoUpdate",
                        code: http.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "Download failed with HTTP \(http.statusCode)"]
                    )
                }

                try FileManager.default.moveItem(at: tempDownloadedURL, to: dmgFileURL)
                self.status = .downloading(update, progress: 0.85)

                // Verify SHA-256 digest if provided by GitHub Releases API
                if let expectedSHA = update.sha256Hex {
                    let dmgData = try Data(contentsOf: dmgFileURL, options: .mappedIfSafe)
                    let actualSHA = SHA256.hash(data: dmgData).map { String(format: "%02x", $0) }.joined()
                    guard actualSHA.lowercased() == expectedSHA.lowercased() else {
                        try? FileManager.default.removeItem(at: workDir)
                        throw NSError(
                            domain: "PastoUpdate",
                            code: -10,
                            userInfo: [NSLocalizedDescriptionKey: "Downloaded DMG checksum mismatch"]
                        )
                    }
                }

                self.status = .installing(update)

                let runningTeamID = Self.extractTeamIdentifier(ofAppAt: targetAppURL.path)
                let stagedAppURL = try await Task.detached(priority: .userInitiated) {
                    try Self.mountVerifyAndStageApp(
                        dmgURL: dmgFileURL,
                        workDir: workDir,
                        expectedTeamID: runningTeamID
                    )
                }.value

                try Self.spawnDetachedSwapAndRelaunch(
                    stagedAppURL: stagedAppURL,
                    targetAppURL: targetAppURL,
                    workDir: workDir,
                    currentPID: ProcessInfo.processInfo.processIdentifier
                )

                NSApp.terminate(nil)
            } catch {
                self.status = .error("Update failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Code-Signature Verification & Detached Relaunch Helpers

    private nonisolated static func extractTeamIdentifier(ofAppAt appPath: String) -> String? {
        let res = runProcess("/usr/bin/codesign", arguments: ["-dv", appPath])
        let combined = res.stdout + "\n" + res.stderr
        for line in combined.components(separatedBy: .newlines) {
            if line.hasPrefix("TeamIdentifier=") {
                let team = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !team.isEmpty && team != "not set" {
                    return team
                }
            }
        }
        return nil
    }

    private nonisolated static func mountVerifyAndStageApp(
        dmgURL: URL,
        workDir: URL,
        expectedTeamID: String?
    ) throws -> URL {
        let mountDir = workDir.appendingPathComponent("mnt", isDirectory: true)
        let stageDir = workDir.appendingPathComponent("staged", isDirectory: true)
        try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)

        let attach = runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-readonly", "-noverify", dmgURL.path, "-mountpoint", mountDir.path]
        )
        guard attach.exitCode == 0 else {
            throw NSError(
                domain: "PastoUpdate",
                code: Int(attach.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "Could not mount update disk image"]
            )
        }
        defer {
            _ = runProcess("/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-force"])
        }

        let mountedAppURL = mountDir.appendingPathComponent("Pasto.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: mountedAppURL.path) else {
            throw NSError(
                domain: "PastoUpdate",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "Pasto.app was not found inside the downloaded DMG"]
            )
        }

        // Verify valid code signature on downloaded bundle
        let verify = runProcess("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", mountedAppURL.path])
        guard verify.exitCode == 0 else {
            throw NSError(
                domain: "PastoUpdate",
                code: Int(verify.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "Code signature verification failed on downloaded update"]
            )
        }

        // Enforce matching Apple Developer Team ID when current build is Developer ID signed
        if let expectedTeamID {
            let downloadedTeamID = extractTeamIdentifier(ofAppAt: mountedAppURL.path)
            guard downloadedTeamID == expectedTeamID else {
                throw NSError(
                    domain: "PastoUpdate",
                    code: -21,
                    userInfo: [NSLocalizedDescriptionKey: "Downloaded update Team ID (\(downloadedTeamID ?? "none")) does not match \(expectedTeamID)"]
                )
            }
        }

        let stagedAppURL = stageDir.appendingPathComponent("Pasto.app", isDirectory: true)
        let copyRes = runProcess("/usr/bin/ditto", arguments: [mountedAppURL.path, stagedAppURL.path])
        guard copyRes.exitCode == 0 else {
            throw NSError(
                domain: "PastoUpdate",
                code: Int(copyRes.exitCode),
                userInfo: [NSLocalizedDescriptionKey: "Failed to stage updated Pasto.app"]
            )
        }
        return stagedAppURL
    }

    private nonisolated static func spawnDetachedSwapAndRelaunch(
        stagedAppURL: URL,
        targetAppURL: URL,
        workDir: URL,
        currentPID: pid_t
    ) throws {
        let scriptURL = workDir.appendingPathComponent("relaunch.sh")
        let cliLinkPath = (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/pasto")

        let script = """
        #!/bin/sh
        OLD_PID="\(currentPID)"
        STAGED="\(stagedAppURL.path)"
        TARGET="\(targetAppURL.path)"
        WORK="\(workDir.path)"
        CLI_LINK="\(cliLinkPath)"

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ $i -lt 50 ]; do
          sleep 0.15
          i=$((i + 1))
        done

        rm -rf "$TARGET"
        /usr/bin/ditto "$STAGED" "$TARGET"
        /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
        if [ -L "$CLI_LINK" ] || [ -e "$CLI_LINK" ]; then
          ln -sf "$TARGET/Contents/MacOS/pasto-cli" "$CLI_LINK" 2>/dev/null || true
        fi
        /usr/bin/open "$TARGET"
        rm -rf "$WORK"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        _ = Darwin.chmod(scriptURL.path, mode_t(S_IRWXU))

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "/usr/bin/nohup \"\(scriptURL.path)\" >/dev/null 2>&1 &"]
        try proc.run()
    }

    private nonisolated static func runProcess(_ launchPath: String, arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (-1, "", error.localizedDescription)
        }
        let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (process.terminationStatus, outStr, errStr)
    }
}

// MARK: - Software Update Window (Opened from Menu Bar Right-Click "Check for Updates…")

@MainActor
public final class UpdateWindowController {
    public static let shared = UpdateWindowController()

    private var window: NSWindow?
    private var windowDelegate: CloseDelegate?
    private var closeKeyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var openProtectionUntil: TimeInterval = 0

    public var updateWindow: NSWindow? {
        window
    }

    private init() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let win = self.window, win.isVisible else { return }
                if ProcessInfo.processInfo.systemUptime < self.openProtectionUntil {
                    DispatchQueue.main.async { [weak self] in
                        self?.reinforceFocus()
                    }
                } else {
                    win.level = .normal
                }
            }
        }
    }

    public func showAndCheck(triggerCheck: Bool = true) {
        if window == nil {
            createWindow()
        }
        guard let targetWindow = window else { return }

        openProtectionUntil = ProcessInfo.processInfo.systemUptime + 0.65
        targetWindow.level = .floating
        NSApp.activate()
        targetWindow.orderFrontRegardless()
        targetWindow.makeKeyAndOrderFront(nil)

        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                self?.reinforceFocus()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.reinforceFocus()
        }

        if triggerCheck {
            UpdateManager.shared.checkForUpdates(userInitiated: true)
        }
    }

    public func close() {
        window?.close()
    }

    private func reinforceFocus() {
        guard let win = window, win.isVisible, openProtectionUntil > 0 else { return }
        win.level = .floating
        NSApp.activate()
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
    }

    private func createWindow() {
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = String(localized: "Software Update — Pasto")
        newWindow.level = .floating
        newWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        newWindow.contentView = NSHostingView(rootView: SoftwareUpdateModalView { [weak self] in
            self?.close()
        })
        newWindow.center()
        newWindow.isReleasedWhenClosed = false

        if closeKeyMonitor == nil {
            closeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let win = self?.window,
                      win.isVisible,
                      win.isKeyWindow,
                      event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "w" else {
                    return event
                }
                win.performClose(nil)
                return nil
            }
        }

        let delegate = CloseDelegate { [weak self] in
            if let monitor = self?.closeKeyMonitor {
                NSEvent.removeMonitor(monitor)
                self?.closeKeyMonitor = nil
            }
            self?.openProtectionUntil = 0
            self?.window = nil
            self?.windowDelegate = nil
        }
        newWindow.delegate = delegate
        windowDelegate = delegate
        window = newWindow
    }

    private final class CloseDelegate: NSObject, NSWindowDelegate {
        private let onClose: () -> Void
        init(onClose: @escaping () -> Void) { self.onClose = onClose }
        func windowWillClose(_ notification: Notification) { onClose() }
    }
}

struct SoftwareUpdateModalView: View {
    @ObservedObject private var updater = UpdateManager.shared
    @ObservedObject private var settings = SettingsManager.shared
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Pasto")
                        .font(.system(size: 17, weight: .bold))
                    Text("Installed version: v\(updater.currentVersionString) (build \(updater.currentBuildString))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    statusSummaryText
                }
                Spacer()
            }

            if let update = updater.availableUpdate {
                ScrollView {
                    Text(update.releaseNotes.isEmpty ? "A new version of Pasto is ready to install." : update.releaseNotes)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxHeight: 130)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                )
            } else {
                Spacer(minLength: 8)
            }

            if case .downloading(_, let progress) = updater.status {
                ProgressView(value: progress, total: 1.0) {
                    Text("Downloading update…")
                        .font(.caption)
                }
            } else if case .installing = updater.status {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Verifying signature & restarting Pasto…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            HStack {
                Toggle("Check automatically", isOn: $settings.checkForUpdatesAutomatically)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))

                Spacer()

                Button("Close", action: onClose)
                    .keyboardShortcut(.escape, modifiers: [])

                if let update = updater.availableUpdate {
                    Button {
                        updater.installAvailableUpdate()
                    } label: {
                        Label("Update to v\(update.version.raw)", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy)
                    .keyboardShortcut(.return, modifiers: [])
                } else {
                    Button {
                        updater.checkForUpdates(userInitiated: true)
                    } label: {
                        Text(updater.status == .checking ? "Checking…" : "Check Again")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy)
                }
            }
        }
        .padding(20)
        .frame(width: 460, height: 320)
    }

    private var isBusy: Bool {
        switch updater.status {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    private var statusSummaryText: some View {
        switch updater.status {
        case .idle:
            Text("Ready to check GitHub Releases.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Checking GitHub Releases…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        case .upToDate:
            Label("Pasto is up to date!", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.green)
        case .updateAvailable(let update):
            Label("Update available: Pasto v\(update.version.raw)", systemImage: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(hex: "#0A84FF") ?? .accentColor)
        case .downloading(let update, _):
            Text("Downloading Pasto v\(update.version.raw)…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(hex: "#0A84FF") ?? .accentColor)
        case .installing(let update):
            Text("Installing Pasto v\(update.version.raw)…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(hex: "#0A84FF") ?? .accentColor)
        case .error(let msg):
            Text(msg)
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
                .lineLimit(2)
        }
    }
}

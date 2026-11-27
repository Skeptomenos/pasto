import AppKit
import CoreGraphics
import Foundation

/// Metadata captured from the frontmost macOS application when an item is copied.
public struct SourceAppInfo: Equatable, Sendable {
    public let bundleID: String?
    public let name: String
    public let bundlePath: String?
    public let colorHex: String

    public init(bundleID: String?, name: String, bundlePath: String?, colorHex: String) {
        self.bundleID = bundleID
        self.name = name
        self.bundlePath = bundlePath
        self.colorHex = colorHex
    }
}

/// Resolves source application names, icons, and vibrant Paste-style card header colors.
final class SourceAppHelper {
    static let shared = SourceAppHelper()

    private var iconCache: [String: NSImage] = [:]
    private var colorCache: [String: String] = [:]
    private var workspaceObserver: NSObjectProtocol?

    /// Most recently active external (non-Pasto) application.
    private(set) var lastActiveExternalApp: NSRunningApplication?

    /// Curated Paste-authentic header colors for common macOS & developer apps.
    private static let curatedAppColors: [String: String] = [
        "com.apple.Safari": "#0A84FF",
        "com.apple.SafariTechnologyPreview": "#5E5CE6",
        "com.apple.mail": "#1A8CFF",
        "com.apple.Notes": "#EEB516",
        "com.apple.MobileSMS": "#32C759",
        "com.apple.Maps": "#34C759",
        "com.apple.Photos": "#F23B3B",
        "com.apple.Music": "#FA2D55",
        "com.apple.podcasts": "#AF52DE",
        "com.apple.iBooksX": "#F5821F",
        "com.apple.finder": "#007AFF",
        "com.apple.dt.Xcode": "#147EFB",
        "com.apple.Terminal": "#2C2C2E",
        "com.apple.iCal": "#FF3B30",
        "com.apple.reminders": "#007AFF",
        "com.apple.Preview": "#0A84FF",
        "com.apple.TextEdit": "#5856D6",
        "com.apple.iWork.Pages": "#F5821F",
        "com.apple.iWork.Numbers": "#30D158",
        "com.apple.iWork.Keynote": "#0A84FF",
        "com.apple.Dictionary": "#D9383A",
        "com.google.Chrome": "#EA4335",
        "company.thebrowser.Browser": "#5856D6",
        "org.mozilla.firefox": "#FF7139",
        "com.brave.Browser": "#FB542B",
        "com.microsoft.VSCode": "#007ACC",
        "com.todesktop.230313mzl4w4u92": "#252529", // Cursor
        "dev.zed.Zed": "#0A84FF",
        "com.mitchellh.ghostty": "#2B2D38",
        "com.googlecode.iterm2": "#24292E",
        "dev.warp.Warp-Stable": "#3B4252",
        "com.tinyspeck.slackmacgap": "#611F69",
        "com.hnc.Discord": "#5865F2",
        "com.figma.Desktop": "#F24E1E",
        "com.bohemiancoding.sketch3": "#FDB300",
        "notion.id": "#2F2F2F",
        "com.linear": "#5E6AD2",
        "md.obsidian": "#7C3AED",
        "com.spotify.client": "#1DB954",
        "ru.keepcoder.Telegram": "#24A1DE",
        "net.whatsapp.WhatsApp": "#25D366"
    ]

    private init() {
        if let front = NSWorkspace.shared.frontmostApplication,
           !Self.isCurrentProcess(front),
           !front.isTerminated {
            lastActiveExternalApp = front
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  !app.isTerminated,
                  !Self.isCurrentProcess(app) else {
                return
            }
            MainActor.assumeIsolated {
                self?.lastActiveExternalApp = app
            }
        }
    }

    static func isCurrentProcess(_ app: NSRunningApplication) -> Bool {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        if let myBundleID = Bundle.main.bundleIdentifier,
           app.bundleIdentifier == myBundleID {
            return true
        }
        return false
    }

    /// Resolves the external target application to paste into, never returning Pasto itself.
    func resolveTargetApplication(preferred: NSRunningApplication? = nil) -> NSRunningApplication? {
        if let preferred, !preferred.isTerminated, !Self.isCurrentProcess(preferred) {
            lastActiveExternalApp = preferred
            return preferred
        }
        if let front = NSWorkspace.shared.frontmostApplication,
           !front.isTerminated,
           !Self.isCurrentProcess(front) {
            lastActiveExternalApp = front
            return front
        }
        if let cached = lastActiveExternalApp,
           !cached.isTerminated,
           !Self.isCurrentProcess(cached) {
            return cached
        }
        return nil
    }

    /// Captures the active source application at the moment the clipboard changes.
    func captureFrontmostApp() -> SourceAppInfo? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }

        // Ignore Pasto itself if our panel or preferences happened to be active
        if Self.isCurrentProcess(frontApp) {
            return nil
        }
        lastActiveExternalApp = frontApp

        let bundleID = frontApp.bundleIdentifier
        let bundlePath = frontApp.bundleURL?.path
        let name = frontApp.localizedName
            ?? bundlePath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
            ?? "Mac"

        let colorHex = resolveColorHex(bundleID: bundleID, bundlePath: bundlePath, fallbackIcon: frontApp.icon)
        return SourceAppInfo(
            bundleID: bundleID,
            name: name,
            bundlePath: bundlePath,
            colorHex: colorHex
        )
    }

    /// Resolves and caches the application's macOS icon for fast rendering inside horizontal card carousels.
    func icon(bundleID: String?, bundlePath: String?) -> NSImage? {
        let cacheKey = bundleID ?? bundlePath ?? ""
        guard !cacheKey.isEmpty else { return nil }

        if let cached = iconCache[cacheKey] {
            return cached
        }

        var resolvedPath = bundlePath
        if (resolvedPath == nil || !FileManager.default.fileExists(atPath: resolvedPath!)),
           let bundleID,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            resolvedPath = appURL.path
        }

        guard let path = resolvedPath, FileManager.default.fileExists(atPath: path) else {
            return nil
        }

        let image = NSWorkspace.shared.icon(forFile: path)
        iconCache[cacheKey] = image
        return image
    }

    func resolveColorHex(bundleID: String?, bundlePath: String?, fallbackIcon: NSImage? = nil) -> String {
        if let bundleID, let curated = Self.curatedAppColors[bundleID] {
            return curated
        }

        let cacheKey = bundleID ?? bundlePath ?? ""
        if !cacheKey.isEmpty, let cached = colorCache[cacheKey] {
            return cached
        }

        let appIcon = fallbackIcon ?? icon(bundleID: bundleID, bundlePath: bundlePath)
        if let appIcon, let extracted = Self.extractDominantVibrantHex(from: appIcon) {
            if !cacheKey.isEmpty {
                colorCache[cacheKey] = extracted
            }
            return extracted
        }

        return "#0A84FF"
    }

    /// Extracts a rich, legible Paste-style header color from any macOS application icon.
    nonisolated static func extractDominantVibrantHex(from image: NSImage) -> String? {
        let sampleSize = 24
        var rect = NSRect(x: 0, y: 0, width: sampleSize, height: sampleSize)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            return nil
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        // Bucket hues into 12 bins + 1 dark neutral bin
        var binWeights = [Double](repeating: 0, count: 12)
        var binR = [Double](repeating: 0, count: 12)
        var binG = [Double](repeating: 0, count: 12)
        var binB = [Double](repeating: 0, count: 12)
        var darkCount = 0
        var opaqueCount = 0

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[idx + 3]) / 255.0
            guard a > 0.5 else { continue }
            opaqueCount += 1

            let r = (Double(pixels[idx]) / 255.0) / a
            let g = (Double(pixels[idx + 1]) / 255.0) / a
            let b = (Double(pixels[idx + 2]) / 255.0) / a

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            let sat = maxC > 0 ? delta / maxC : 0

            if maxC < 0.28 {
                darkCount += 1
            }

            // Skip near-white / desaturated background squircle pixels
            guard sat >= 0.22, maxC >= 0.22 else { continue }

            var hue: Double = 0
            if delta > 0.001 {
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
                } else if maxC == g {
                    hue = ((b - r) / delta) + 2
                } else {
                    hue = ((r - g) / delta) + 4
                }
                hue *= 60
                if hue < 0 { hue += 360 }
            }

            let bin = min(11, max(0, Int(hue / 30.0)))
            let weight = sat * (0.4 + 0.6 * maxC)
            binWeights[bin] += weight
            binR[bin] += r * weight
            binG[bin] += g * weight
            binB[bin] += b * weight
        }

        if let best = binWeights.enumerated().max(by: { $0.element < $1.element }),
           best.element > 1.5 {
            let w = best.element
            var r = (binR[best.offset] / w).clamped(to: 0...1)
            var g = (binG[best.offset] / w).clamped(to: 0...1)
            var b = (binB[best.offset] / w).clamped(to: 0...1)

            // Ensure white header text stays crisp on top of the extracted color
            let luminance = 0.299 * r + 0.587 * g + 0.114 * b
            if luminance > 0.76 {
                r *= 0.82
                g *= 0.82
                b *= 0.82
            }

            return String(
                format: "#%02X%02X%02X",
                Int((r * 255).rounded()),
                Int((g * 255).rounded()),
                Int((b * 255).rounded())
            )
        }

        // Mostly dark monochrome icon (like Terminal, Notion, Cursor)
        if opaqueCount > 0 && Double(darkCount) / Double(opaqueCount) > 0.35 {
            return "#28282C"
        }

        return nil
    }
}

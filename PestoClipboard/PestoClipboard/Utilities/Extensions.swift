import Foundation
import AppKit

// MARK: - Date Extensions

extension Date {
    /// Returns a relative time string like "2 minutes ago" or "Yesterday"
    var relativeTimeString: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: self, relativeTo: Date())
    }

    /// Returns a Paste-style human relative timestamp ("just now", "3 minutes ago", "2 hours ago").
    var pasteRelativeTimeString: String {
        let seconds = Date().timeIntervalSince(self)
        if seconds < 45 {
            return String(localized: "just now")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: self, relativeTo: Date())
    }

    /// Compact relative timestamp for Compact Mode cards ("now", "3m", "2h", "4d").
    var pasteCompactTimeString: String {
        let seconds = Int(max(0, Date().timeIntervalSince(self)))
        if seconds < 60 { return String(localized: "now") }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86_400 { return "\(seconds / 3600)h" }
        if seconds < 604_800 { return "\(seconds / 86_400)d" }
        return "\(seconds / 604_800)w"
    }
}

// MARK: - String Extensions

extension String {
    /// Returns a truncated version of the string if it exceeds maxLength
    func truncated(to maxLength: Int, trailing: String = "...") -> String {
        if count > maxLength {
            return String(prefix(maxLength - trailing.count)) + trailing
        }
        return self
    }

    /// Checks if the string is a valid URL
    var isValidURL: Bool {
        guard let url = URL(string: self) else { return false }
        return url.scheme == "http" || url.scheme == "https"
    }
}

// MARK: - Data Extensions

extension Data {
    /// Returns a human-readable file size string
    var fileSizeString: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(count))
    }
}

// MARK: - URL Extensions

extension URL {
    /// Returns the file icon for this URL
    var fileIcon: NSImage? {
        NSWorkspace.shared.icon(forFile: path)
    }
}

// MARK: - Comparable Extensions

extension Comparable {
    /// Returns self clamped to the given range
    nonisolated func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

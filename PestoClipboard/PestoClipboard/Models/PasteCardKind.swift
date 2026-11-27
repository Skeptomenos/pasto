import Foundation
import SwiftUI

/// Semantic card classification matching Paste's visual card types and smart search filters.
public enum PasteCardKind: String, CaseIterable, Identifiable, Sendable {
    case text = "text"
    case link = "link"
    case image = "image"
    case file = "file"
    case color = "color"
    case code = "code"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .text: return String(localized: "Text")
        case .link: return String(localized: "Link")
        case .image: return String(localized: "Image")
        case .file: return String(localized: "File")
        case .color: return String(localized: "Color")
        case .code: return String(localized: "Code")
        }
    }

    public var systemImage: String {
        switch self {
        case .text: return "doc.text"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "folder"
        case .color: return "paintpalette"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// Signature Paste fallback header color when no source application color is recorded.
    public var defaultHeaderHex: String {
        switch self {
        case .text: return "#EEB516"   // Warm Notes amber
        case .link: return "#0A84FF"   // Vibrant Safari blue
        case .image: return "#F23B3B"  // Vibrant Photos coral
        case .file: return "#007AFF"   // Finder blue
        case .color: return "#5856D6"  // Indigo
        case .code: return "#282A36"   // Developer dark slate
        }
    }
}

/// Date range filters for Paste's Power Search bar.
public enum HistoryDateFilter: String, CaseIterable, Identifiable, Sendable {
    case today = "today"
    case yesterday = "yesterday"
    case last7Days = "last7Days"
    case last30Days = "last30Days"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .today: return String(localized: "Today")
        case .yesterday: return String(localized: "Yesterday")
        case .last7Days: return String(localized: "Last week")
        case .last30Days: return String(localized: "Last month")
        }
    }

    public var systemImage: String {
        "calendar"
    }

    public func matches(_ date: Date, now: Date = Date()) -> Bool {
        let calendar = Calendar.current
        switch self {
        case .today:
            return calendar.isDateInToday(date)
        case .yesterday:
            return calendar.isDateInYesterday(date)
        case .last7Days:
            guard let start = calendar.date(byAdding: .day, value: -7, to: now) else { return true }
            return date >= start
        case .last30Days:
            guard let start = calendar.date(byAdding: .day, value: -30, to: now) else { return true }
            return date >= start
        }
    }
}

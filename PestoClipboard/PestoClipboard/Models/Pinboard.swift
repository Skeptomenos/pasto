import CoreData
import AppKit
import SwiftUI

// MARK: - Pinboard Color Palette (Paste Signature Colors)

public enum PinboardColor: String, CaseIterable, Identifiable, Sendable {
    case red = "#FF453A"
    case orange = "#FF9F0A"
    case yellow = "#FFD60A"
    case green = "#30D158"
    case mint = "#00C7BE"
    case blue = "#0A84FF"
    case indigo = "#5856D6"
    case purple = "#BF5AF2"
    case pink = "#FF2D55"
    case gray = "#8E8E93"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .red: return String(localized: "Red")
        case .orange: return String(localized: "Orange")
        case .yellow: return String(localized: "Yellow")
        case .green: return String(localized: "Green")
        case .mint: return String(localized: "Mint")
        case .blue: return String(localized: "Blue")
        case .indigo: return String(localized: "Indigo")
        case .purple: return String(localized: "Purple")
        case .pink: return String(localized: "Pink")
        case .gray: return String(localized: "Gray")
        }
    }

    public var color: Color {
        Color(hex: rawValue) ?? .accentColor
    }

    public var nsColor: NSColor {
        NSColor(hex: rawValue) ?? .controlAccentColor
    }
}

// MARK: - Pinboard Managed Object

@objc(Pinboard)
public class Pinboard: NSManagedObject, Identifiable {
    @NSManaged public var id: UUID
    @NSManaged public var name: String
    @NSManaged public var colorHex: String
    @NSManaged public var sortOrder: Int16
    @NSManaged public var createdAt: Date
    @NSManaged public var items: Set<ClipboardItem>?

    // MARK: - Computed Properties

    var pinboardColor: PinboardColor {
        PinboardColor(rawValue: colorHex.uppercased()) ?? .blue
    }

    var swiftUIColor: Color {
        Color(hex: colorHex) ?? .blue
    }

    var nsColor: NSColor {
        NSColor(hex: colorHex) ?? .systemBlue
    }

    var sortedItems: [ClipboardItem] {
        (items ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    var itemCount: Int {
        items?.count ?? 0
    }

    // MARK: - Factory

    @discardableResult
    static func create(
        in context: NSManagedObjectContext,
        name: String,
        colorHex: String = PinboardColor.blue.rawValue,
        sortOrder: Int16 = 0
    ) -> Pinboard {
        let pinboard = Pinboard(context: context)
        pinboard.id = UUID()
        pinboard.name = name
        pinboard.colorHex = colorHex
        pinboard.sortOrder = sortOrder
        pinboard.createdAt = Date()
        return pinboard
    }
}

// MARK: - Fetch Requests

extension Pinboard {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<Pinboard> {
        NSFetchRequest<Pinboard>(entityName: "Pinboard")
    }

    static func allPinboardsFetchRequest() -> NSFetchRequest<Pinboard> {
        let request = fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(keyPath: \Pinboard.sortOrder, ascending: true),
            NSSortDescriptor(keyPath: \Pinboard.createdAt, ascending: true)
        ]
        return request
    }
}

import CoreData
import AppKit

@objc(ClipboardItem)
public class ClipboardItem: NSManagedObject, Identifiable {
    @NSManaged public var id: UUID
    @NSManaged public var createdAt: Date
    @NSManaged public var contentType: String
    @NSManaged public var contentHash: String
    @NSManaged public var textContent: String?
    @NSManaged public var rtfData: Data?
    @NSManaged public var imageData: Data?
    @NSManaged public var thumbnailData: Data?
    @NSManaged public var fileURLsData: Data?
    @NSManaged public var isPinned: Bool
    @NSManaged public var totalSizeBytes: Int64
    @NSManaged public var contents: Set<ClipboardItemContent>?

    // MARK: - Paste Rich Metadata Attributes

    @NSManaged public var sourceAppBundleID: String?
    @NSManaged public var sourceAppName: String?
    @NSManaged public var sourceAppPath: String?
    @NSManaged public var sourceAppColorHex: String?
    @NSManaged public var customTitle: String?
    @NSManaged public var detectedColorHex: String?
    @NSManaged public var detectedURL: String?
    @NSManaged public var linkTitle: String?
    @NSManaged public var linkPreviewData: Data?
    @NSManaged public var ocrText: String?
    @NSManaged public var searchableText: String?
    @NSManaged public var imageWidth: Int32
    @NSManaged public var imageHeight: Int32
    @NSManaged public var pinboards: Set<Pinboard>?

    // MARK: - Computed Properties

    var itemType: ClipboardItemType {
        ClipboardItemType(rawValue: contentType) ?? .text
    }

    /// Semantic Paste card classification (Text, Link, Image, File, Color, Code).
    var cardKind: PasteCardKind {
        switch itemType {
        case .image:
            return .image
        case .file:
            return .file
        case .text, .rtf:
            if detectedColorHex != nil || ColorParser.parse(textContent) != nil {
                return .color
            }
            if detectedURL != nil || MetadataEnrichmentService.detectSingleURL(in: textContent) != nil {
                return .link
            }
            if CodeDetector.looksLikeCode(textContent) {
                return .code
            }
            return .text
        }
    }

    var parsedColor: ParsedColor? {
        if let hex = detectedColorHex, let parsed = ColorParser.parse(hex) {
            return parsed
        }
        return ColorParser.parse(textContent)
    }

    var effectiveHeaderColorHex: String {
        if let color = parsedColor {
            return color.hex
        }
        if let appHex = sourceAppColorHex, !appHex.isEmpty {
            return appHex
        }
        return cardKind.defaultHeaderHex
    }

    var sortedPinboards: [Pinboard] {
        (pinboards ?? []).sorted {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.createdAt < $1.createdAt
        }
    }

    var urlValue: URL? {
        if let detectedURL, let url = URL(string: detectedURL) {
            return url
        }
        return MetadataEnrichmentService.detectSingleURL(in: textContent)
    }

    var urlHostDisplay: String? {
        guard let url = urlValue, let host = url.host else { return nil }
        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path
        if path.isEmpty || path == "/" {
            return cleanHost
        }
        return cleanHost + path
    }

    var imageDimensionsText: String? {
        if imageWidth > 0 && imageHeight > 0 {
            return "\(imageWidth) × \(imageHeight)"
        }
        return nil
    }

    var characterCount: Int {
        textContent?.count ?? 0
    }

    var fileURLs: [URL]? {
        get {
            guard let data = fileURLsData else { return nil }
            return try? JSONDecoder().decode([URL].self, from: data)
        }
        set {
            fileURLsData = try? JSONEncoder().encode(newValue)
            if let urls = newValue, !urls.isEmpty {
                searchableText = urls.map { $0.path }.joined(separator: "\n")
            } else {
                searchableText = nil
            }
        }
    }

    var thumbnailImage: NSImage? {
        guard let data = thumbnailData else { return nil }
        return NSImage(data: data)
    }

    var fullImage: NSImage? {
        guard let data = imageData else { return nil }
        return NSImage(data: data)
    }

    var attributedString: NSAttributedString? {
        guard let data = rtfData else { return nil }
        return NSAttributedString(rtf: data, documentAttributes: nil)
    }

    var displayText: String {
        switch itemType {
        case .text, .rtf:
            return textContent ?? ""
        case .image:
            return "Image"
        case .file:
            if let urls = fileURLs {
                if urls.count == 1 {
                    return urls[0].lastPathComponent
                } else {
                    return "\(urls.count) files"
                }
            }
            return "File"
        }
    }

    var previewText: String {
        let text = displayText
        let maxLength = 200
        if text.count > maxLength {
            return String(text.prefix(maxLength)) + "..."
        }
        return text
    }

    // MARK: - Factory Methods

    static func create(
        in context: NSManagedObjectContext,
        type: ClipboardItemType,
        textContent: String? = nil,
        rtfData: Data? = nil,
        imageData: Data? = nil,
        thumbnailData: Data? = nil,
        fileURLs: [URL]? = nil,
        contentHash: String,
        sourceApp: SourceAppInfo? = nil
    ) -> ClipboardItem {
        let item = ClipboardItem(context: context)
        item.id = UUID()
        item.createdAt = Date()
        item.contentType = type.rawValue
        item.contentHash = contentHash
        item.textContent = textContent
        item.rtfData = rtfData
        item.imageData = imageData
        item.thumbnailData = thumbnailData
        item.fileURLs = fileURLs
        item.isPinned = false

        if let sourceApp {
            item.sourceAppBundleID = sourceApp.bundleID
            item.sourceAppName = sourceApp.name
            item.sourceAppPath = sourceApp.bundlePath
            item.sourceAppColorHex = sourceApp.colorHex
        }

        if let textContent {
            if let parsedColor = ColorParser.parse(textContent) {
                item.detectedColorHex = parsedColor.hex
            } else if let url = MetadataEnrichmentService.detectSingleURL(in: textContent) {
                item.detectedURL = url.absoluteString
            }
        }

        if let imageData,
           let dims = MetadataEnrichmentService.extractImageDimensions(from: imageData) {
            item.imageWidth = Int32(dims.width)
            item.imageHeight = Int32(dims.height)
        }

        return item
    }
}

// MARK: - Fetch Requests

extension ClipboardItem {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<ClipboardItem> {
        NSFetchRequest<ClipboardItem>(entityName: "ClipboardItem")
    }

    static func allItemsFetchRequest() -> NSFetchRequest<ClipboardItem> {
        let request = fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \ClipboardItem.createdAt, ascending: false)]
        return request
    }

    static func searchFetchRequest(query: String) -> NSFetchRequest<ClipboardItem> {
        let request = fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \ClipboardItem.createdAt, ascending: false)]
        if !query.isEmpty {
            request.predicate = NSPredicate(
                format: "textContent CONTAINS[cd] %@ OR customTitle CONTAINS[cd] %@ OR linkTitle CONTAINS[cd] %@ OR detectedURL CONTAINS[cd] %@ OR sourceAppName CONTAINS[cd] %@ OR ocrText CONTAINS[cd] %@ OR searchableText CONTAINS[cd] %@",
                query, query, query, query, query, query, query
            )
        }
        return request
    }

    static func fetchRequest(byHash hash: String) -> NSFetchRequest<ClipboardItem> {
        let request = fetchRequest()
        request.predicate = NSPredicate(format: "contentHash == %@", hash)
        request.fetchLimit = 1
        return request
    }
}

import AppKit
import Combine

/// Decorator for ClipboardItem that provides lazy loading of binary data (images, link previews, QuickLook thumbnails).
/// Used in the UI layer to avoid loading all clipboard item binary blobs into memory at once.
@MainActor
class ClipboardItemDecorator: ObservableObject, Identifiable, Hashable {
    let id: UUID
    let item: ClipboardItem

    // Lazy-loaded media assets (not loaded until visible in horizontal card stream)
    @Published private(set) var thumbnailImage: NSImage?
    @Published private(set) var linkPreviewImage: NSImage?
    @Published private(set) var fileThumbnailImage: NSImage?

    // Track visibility state for memory management
    var isVisible: Bool = false

    private var thumbnailTask: Task<Void, Never>?
    private var filePreviewTask: Task<Void, Never>?

    // Immutable metadata cached at init
    let totalSizeBytes: Int64
    let contentType: String
    let itemType: ClipboardItemType
    let fileURLs: [URL]?

    // Live mutable metadata read directly from the managed object
    var isPinned: Bool { item.isPinned }
    var createdAt: Date {
        SettingsManager.shared.sortOrder == .recentlyUsed ? item.effectiveSortDate : item.createdAt
    }
    var capturedAt: Date { item.createdAt }
    var textContent: String? { item.textContent }
    var displayText: String { item.displayText }
    var previewText: String { item.previewText }

    // Paste card live metadata
    var cardKind: PasteCardKind { item.cardKind }
    var customTitle: String? { item.customTitle }
    var sourceAppBundleID: String? { item.sourceAppBundleID }
    var sourceAppName: String? { item.sourceAppName }
    var sourceAppPath: String? { item.sourceAppPath }
    var headerColorHex: String { item.effectiveHeaderColorHex }
    var parsedColor: ParsedColor? { item.parsedColor }
    var detectedURL: String? { item.detectedURL }
    var urlValue: URL? { item.urlValue }
    var urlHostDisplay: String? { item.urlHostDisplay }
    var linkTitle: String? { item.linkTitle }
    var ocrText: String? { item.ocrText }
    var imageWidth: Int { Int(item.imageWidth) }
    var imageHeight: Int { Int(item.imageHeight) }
    var imageDimensionsText: String? { item.imageDimensionsText }
    var characterCount: Int { item.characterCount }
    var pinboards: [Pinboard] { item.sortedPinboards }

    var sourceAppIcon: NSImage? {
        SourceAppHelper.shared.icon(bundleID: item.sourceAppBundleID, bundlePath: item.sourceAppPath)
    }

    /// Title displayed in the colored card header (uses custom title if set, else semantic Paste type name).
    var headerTitle: String {
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return item.cardKind.displayName
    }

    init(item: ClipboardItem) {
        self.id = item.id
        self.item = item
        self.totalSizeBytes = item.totalSizeBytes
        self.contentType = item.contentType
        self.itemType = item.itemType
        self.fileURLs = item.fileURLs
    }

    /// Notifies observing cards that mutable metadata (pinboards, custom title, link preview, edit) changed.
    func refreshMetadata() {
        if linkPreviewImage == nil, let previewData = item.linkPreviewData {
            linkPreviewImage = NSImage(data: previewData)
        }
        objectWillChange.send()
    }

    // MARK: - Lazy Loading

    /// Call when the card appears in the visible carousel viewport.
    func ensureThumbnailImage() {
        if itemType == .image, thumbnailImage == nil, thumbnailTask == nil {
            thumbnailTask = Task { @MainActor in
                if let data = item.thumbnailData ?? item.imageData {
                    thumbnailImage = NSImage(data: data)
                }
                thumbnailTask = nil
            }
        }

        if linkPreviewImage == nil, let previewData = item.linkPreviewData {
            linkPreviewImage = NSImage(data: previewData)
        }

        if itemType == .file, fileThumbnailImage == nil, filePreviewTask == nil,
           let firstURL = fileURLs?.first {
            filePreviewTask = Task { @MainActor in
                if let qlData = await MetadataEnrichmentService.generateFileThumbnailData(for: firstURL),
                   let image = NSImage(data: qlData) {
                    fileThumbnailImage = image
                }
                filePreviewTask = nil
            }
        }
    }

    /// Releases cached NSImages when scrolled far off-screen or when the drawer hides.
    func cleanupImages() {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        filePreviewTask?.cancel()
        filePreviewTask = nil
        thumbnailImage = nil
        linkPreviewImage = nil
        fileThumbnailImage = nil
    }

    // MARK: - Passthrough Properties

    var attributedString: NSAttributedString? {
        item.attributedString
    }

    var fullImageData: Data? {
        item.imageData
    }

    var fullImage: NSImage? {
        item.fullImage
    }

    // MARK: - Hashable

    static func == (lhs: ClipboardItemDecorator, rhs: ClipboardItemDecorator) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Array Extension for Decorator Wrapping

extension Array where Element == ClipboardItem {
    @MainActor
    func asDecorators() -> [ClipboardItemDecorator] {
        map { ClipboardItemDecorator(item: $0) }
    }
}

import CoreData
import CryptoKit
import AppKit
import Combine

// MARK: - Protocol

protocol ClipboardHistoryManaging: AnyObject {
    var items: [ClipboardItem] { get }

    func fetchItems()
    func searchItems(query: String)
    func addTextItem(_ text: String, rtfData: Data?)
    func addImageItem(imageData: Data, thumbnailData: Data?)
    func addImageItem(contents: [ClipboardMonitor.PasteboardContent], thumbnailData: Data?)
    func addFileItem(urls: [URL])
    func moveToTop(_ item: ClipboardItem)
    func togglePin(_ item: ClipboardItem)
    func updateTextContent(_ item: ClipboardItem, newText: String)
    func deleteItem(_ item: ClipboardItem)
    func deleteItems(at offsets: IndexSet)
    func clearAll()
    func clearAllIncludingStarred()
}

extension ClipboardHistoryManaging {
    func addTextItem(_ text: String, rtfData: Data?, sourceApp: SourceAppInfo?) {
        addTextItem(text, rtfData: rtfData)
    }

    func addImageItem(imageData: Data, thumbnailData: Data?, sourceApp: SourceAppInfo?) {
        addImageItem(imageData: imageData, thumbnailData: thumbnailData)
    }

    func addImageItem(contents: [ClipboardMonitor.PasteboardContent], thumbnailData: Data?, sourceApp: SourceAppInfo?) {
        addImageItem(contents: contents, thumbnailData: thumbnailData)
    }

    func addFileItem(urls: [URL], sourceApp: SourceAppInfo?) {
        addFileItem(urls: urls)
    }
}

// MARK: - Implementation

class ClipboardHistoryManager: ObservableObject, ClipboardHistoryManaging {
    static let shared = ClipboardHistoryManager()

    private let persistenceController: PersistenceController
    private let maxItemsOverride: Int?
    private var cancellables = Set<AnyCancellable>()
    private var autoDeleteTimer: Timer?

    private var maxItems: Int {
        maxItemsOverride ?? SettingsManager.shared.historyLimit
    }

    @Published var items: [ClipboardItem] = []
    @Published var pinboards: [Pinboard] = []
    @Published var lastError: ClipboardError?

    enum ClipboardError: LocalizedError {
        case fetchFailed(Error)
        case saveFailed(Error)
        case searchFailed(Error)

        var errorDescription: String? {
            switch self {
            case .fetchFailed:
                return String(localized: "Failed to load clipboard history")
            case .saveFailed:
                return String(localized: "Failed to save clipboard item")
            case .searchFailed:
                return String(localized: "Failed to search clipboard history")
            }
        }

        var recoverySuggestion: String? {
            String(localized: "Try restarting the app. If the problem persists, your clipboard data may need to be reset.")
        }
    }

    var viewContext: NSManagedObjectContext {
        persistenceController.container.viewContext
    }

    init(persistenceController: PersistenceController = .shared, maxItems: Int? = nil) {
        self.persistenceController = persistenceController
        self.maxItemsOverride = maxItems
        fetchItems()
        fetchPinboards()
        normalizeSinglePinboardMembershipIfNeeded()

        SettingsManager.shared.$sortOrder
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.fetchItems()
            }
            .store(in: &cancellables)
    }

    // MARK: - Fetch History & Pinboards

    private func applyConfiguredSortOrder(_ rawItems: [ClipboardItem]) -> [ClipboardItem] {
        switch SettingsManager.shared.sortOrder {
        case .recentlyUsed:
            return rawItems.sorted {
                let lhs = $0.lastUsedAt ?? $0.createdAt
                let rhs = $1.lastUsedAt ?? $1.createdAt
                if lhs != rhs { return lhs > rhs }
                return $0.createdAt > $1.createdAt
            }
        case .dateAdded:
            return rawItems.sorted { $0.createdAt > $1.createdAt }
        }
    }

    func fetchItems() {
        let request = ClipboardItem.allItemsFetchRequest()
        do {
            let fetched = try viewContext.fetch(request)
            items = applyConfiguredSortOrder(fetched)
        } catch {
            print("Failed to fetch clipboard items: \(error)")
            lastError = .fetchFailed(error)
        }
    }

    func fetchPinboards() {
        let request = Pinboard.allPinboardsFetchRequest()
        do {
            pinboards = try viewContext.fetch(request)
        } catch {
            print("Failed to fetch pinboards: \(error)")
        }
    }

    func searchItems(query: String) {
        let request = ClipboardItem.searchFetchRequest(query: query)
        do {
            let fetched = try viewContext.fetch(request)
            items = applyConfiguredSortOrder(fetched)
        } catch {
            print("Failed to search clipboard items: \(error)")
            lastError = .searchFailed(error)
        }
    }

    // MARK: - Default Starter Pinboards

    func seedDefaultPinboardsIfNeeded() {
        let key = "hasSeededDefaultPastePinboards"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)

        guard pinboards.isEmpty else { return }
        let defaults: [(String, PinboardColor)] = [
            (String(localized: "Useful Links"), .red),
            (String(localized: "Important Notes"), .yellow),
            (String(localized: "Code Snippets"), .blue)
        ]
        for (idx, entry) in defaults.enumerated() {
            Pinboard.create(
                in: viewContext,
                name: entry.0,
                colorHex: entry.1.rawValue,
                sortOrder: Int16(idx)
            )
        }
        savePinboardsAndRefresh()
    }

    // MARK: - Pinboard CRUD & Membership

    @discardableResult
    func createPinboard(name: String, colorHex: String = PinboardColor.blue.rawValue) -> Pinboard {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? String(localized: "New Pinboard") : trimmed
        let nextOrder = Int16((pinboards.map(\.sortOrder).max() ?? -1) + 1)
        let board = Pinboard.create(
            in: viewContext,
            name: finalName,
            colorHex: colorHex,
            sortOrder: nextOrder
        )
        savePinboardsAndRefresh()
        return board
    }

    func renamePinboard(_ pinboard: Pinboard, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pinboard.name = trimmed
        savePinboardsAndRefresh()
        objectWillChange.send()
    }

    func updatePinboardColor(_ pinboard: Pinboard, colorHex: String) {
        pinboard.colorHex = colorHex
        savePinboardsAndRefresh()
        objectWillChange.send()
    }

    func movePinboard(from sourceIndex: Int, to destinationIndex: Int) {
        guard pinboards.indices.contains(sourceIndex),
              pinboards.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        var ordered = pinboards
        let moving = ordered.remove(at: sourceIndex)
        ordered.insert(moving, at: destinationIndex)
        for (idx, board) in ordered.enumerated() {
            board.sortOrder = Int16(idx)
        }
        savePinboardsAndRefresh()
        objectWillChange.send()
    }

    func deletePinboard(_ pinboard: Pinboard) {
        let affectedItems = Array(pinboard.items ?? [])
        viewContext.delete(pinboard)
        for item in affectedItems {
            let remaining = (item.pinboards ?? []).filter { $0 != pinboard && !$0.isDeleted }
            item.pinboards = Set(remaining)
            if remaining.isEmpty {
                item.isPinned = false
            }
        }
        saveAndRefresh()
        fetchPinboards()
    }

    /// Assigns `item` exclusively to `pinboard` (single category per card), moving it from any prior Pinboard.
    func addItem(_ item: ClipboardItem, to pinboard: Pinboard) {
        item.pinboards = [pinboard]
        item.isPinned = true
        saveAndRefresh()
        fetchPinboards()
    }

    func removeItem(_ item: ClipboardItem, from pinboard: Pinboard) {
        var current = item.pinboards ?? []
        current.remove(pinboard)
        item.pinboards = current
        if current.isEmpty {
            item.isPinned = false
        }
        saveAndRefresh()
        fetchPinboards()
    }

    func clearItemCategory(_ item: ClipboardItem) {
        item.pinboards = []
        item.isPinned = false
        saveAndRefresh()
        fetchPinboards()
    }

    /// Ensures any legacy items previously assigned to multiple Pinboards keep only their primary Pinboard.
    private func normalizeSinglePinboardMembershipIfNeeded() {
        var didChange = false
        for item in items {
            let boards = item.sortedPinboards.filter { !$0.isDeleted }
            if boards.count > 1, let primary = boards.first {
                item.pinboards = [primary]
                item.isPinned = true
                didChange = true
            }
        }
        if didChange {
            saveAndRefresh()
            fetchPinboards()
        }
    }

    func toggleItem(_ item: ClipboardItem, in pinboard: Pinboard) {
        if (item.pinboards ?? []).contains(pinboard) {
            removeItem(item, from: pinboard)
        } else {
            addItem(item, to: pinboard)
        }
    }

    func isItem(_ item: ClipboardItem, in pinboard: Pinboard) -> Bool {
        (item.pinboards ?? []).contains(pinboard)
    }

    // MARK: - Add Item

    func addTextItem(_ text: String, rtfData: Data? = nil) {
        addTextItem(text, rtfData: rtfData, sourceApp: nil)
    }

    @discardableResult
    func addTextItem(
        _ text: String,
        rtfData: Data? = nil,
        htmlData: Data? = nil,
        sourceApp: SourceAppInfo?
    ) -> ClipboardItem? {
        let hash = computeHash(for: text)

        if let existingItem = findItem(byHash: hash) {
            if let sourceApp {
                existingItem.sourceAppBundleID = sourceApp.bundleID
                existingItem.sourceAppName = sourceApp.name
                existingItem.sourceAppPath = sourceApp.bundlePath
                existingItem.sourceAppColorHex = sourceApp.colorHex
            }
            if let htmlData, !htmlData.isEmpty,
               !(existingItem.contents ?? []).contains(where: { $0.type == NSPasteboard.PasteboardType.html.rawValue }) {
                _ = ClipboardItemContent.create(
                    in: viewContext,
                    type: NSPasteboard.PasteboardType.html.rawValue,
                    value: htmlData,
                    order: 0,
                    item: existingItem
                )
            }
            moveToTop(existingItem)
            return existingItem
        }

        let itemType: ClipboardItemType = (rtfData != nil || htmlData != nil) ? .rtf : .text
        let item = ClipboardItem.create(
            in: viewContext,
            type: itemType,
            textContent: text,
            rtfData: rtfData,
            contentHash: hash,
            sourceApp: sourceApp
        )

        if let htmlData, !htmlData.isEmpty {
            _ = ClipboardItemContent.create(
                in: viewContext,
                type: NSPasteboard.PasteboardType.html.rawValue,
                value: htmlData,
                order: 0,
                item: item
            )
        }

        saveAndRefresh()
        pruneIfNeeded()

        // Enrich URL metadata in background when captured on persistent store
        if !persistenceController.isInMemory, sourceApp != nil, let url = item.urlValue {
            MetadataEnrichmentService.shared.enrichLinkMetadata(
                for: item.id,
                url: url,
                historyManager: self
            )
        }

        return item
    }

    @discardableResult
    func createManualTextItem(title: String?, text: String, pinboard: Pinboard? = nil) -> ClipboardItem {
        let trimmedText = text
        let hash = computeHash(for: trimmedText + "::\(UUID().uuidString)")
        let item = ClipboardItem.create(
            in: viewContext,
            type: .text,
            textContent: trimmedText,
            contentHash: hash
        )
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        item.customTitle = (cleanTitle?.isEmpty == false) ? cleanTitle : nil
        item.totalSizeBytes = Int64(trimmedText.utf8.count)

        if let pinboard {
            item.pinboards = [pinboard]
            item.isPinned = true
        }

        saveAndRefresh()
        fetchPinboards()
        pruneIfNeeded()

        if !persistenceController.isInMemory, let url = item.urlValue {
            MetadataEnrichmentService.shared.enrichLinkMetadata(
                for: item.id,
                url: url,
                historyManager: self
            )
        }

        return item
    }

    func addImageItem(imageData: Data, thumbnailData: Data?) {
        addImageItem(imageData: imageData, thumbnailData: thumbnailData, sourceApp: nil)
    }

    @discardableResult
    func addImageItem(imageData: Data, thumbnailData: Data?, sourceApp: SourceAppInfo?) -> ClipboardItem {
        let hash = computeHash(for: imageData)

        if let existingItem = findItem(byHash: hash) {
            if let sourceApp {
                existingItem.sourceAppBundleID = sourceApp.bundleID
                existingItem.sourceAppName = sourceApp.name
                existingItem.sourceAppPath = sourceApp.bundlePath
                existingItem.sourceAppColorHex = sourceApp.colorHex
            }
            moveToTop(existingItem)
            return existingItem
        }

        let item = ClipboardItem.create(
            in: viewContext,
            type: .image,
            imageData: imageData,
            thumbnailData: thumbnailData,
            contentHash: hash,
            sourceApp: sourceApp
        )
        item.totalSizeBytes = Int64(imageData.count)

        saveAndRefresh()
        pruneIfNeeded()

        if sourceApp != nil {
            MetadataEnrichmentService.shared.enrichImageOCR(
                for: item.id,
                imageData: imageData,
                historyManager: self
            )
        }

        return item
    }

    func addImageItem(contents: [ClipboardMonitor.PasteboardContent], thumbnailData: Data?) {
        addImageItem(contents: contents, thumbnailData: thumbnailData, sourceApp: nil)
    }

    @discardableResult
    func addImageItem(
        contents: [ClipboardMonitor.PasteboardContent],
        thumbnailData: Data?,
        sourceApp: SourceAppInfo?
    ) -> ClipboardItem? {
        guard !contents.isEmpty else { return nil }

        let combinedData = contents.reduce(Data()) { $0 + $1.data }
        let hash = computeHash(for: combinedData)

        if let existingItem = findItem(byHash: hash) {
            if let sourceApp {
                existingItem.sourceAppBundleID = sourceApp.bundleID
                existingItem.sourceAppName = sourceApp.name
                existingItem.sourceAppPath = sourceApp.bundlePath
                existingItem.sourceAppColorHex = sourceApp.colorHex
            }
            moveToTop(existingItem)
            return existingItem
        }

        let primaryData = contents.first { $0.type == NSPasteboard.PasteboardType.png.rawValue }?.data
            ?? contents.first { $0.type == NSPasteboard.PasteboardType.tiff.rawValue }?.data
            ?? contents.first?.data

        let item = ClipboardItem.create(
            in: viewContext,
            type: .image,
            imageData: primaryData,
            thumbnailData: thumbnailData,
            contentHash: hash,
            sourceApp: sourceApp
        )

        let totalSize = contents.reduce(0) { $0 + $1.data.count }
        item.totalSizeBytes = Int64(totalSize)

        for (index, content) in contents.enumerated() {
            let _ = ClipboardItemContent.create(
                in: viewContext,
                type: content.type,
                value: content.data,
                order: Int16(index),
                item: item
            )
        }

        saveAndRefresh()
        pruneIfNeeded()

        if sourceApp != nil, let primaryData {
            MetadataEnrichmentService.shared.enrichImageOCR(
                for: item.id,
                imageData: primaryData,
                historyManager: self
            )
        }

        return item
    }

    func addFileItem(urls: [URL]) {
        addFileItem(urls: urls, sourceApp: nil)
    }

    @discardableResult
    func addFileItem(urls: [URL], sourceApp: SourceAppInfo?) -> ClipboardItem {
        let urlStrings = urls.map { $0.absoluteString }.sorted()
        let combined = urlStrings.joined(separator: "\n")
        let hash = computeHash(for: combined)

        if let existingItem = findItem(byHash: hash) {
            if let sourceApp {
                existingItem.sourceAppBundleID = sourceApp.bundleID
                existingItem.sourceAppName = sourceApp.name
                existingItem.sourceAppPath = sourceApp.bundlePath
                existingItem.sourceAppColorHex = sourceApp.colorHex
            }
            moveToTop(existingItem)
            return existingItem
        }

        let item = ClipboardItem.create(
            in: viewContext,
            type: .file,
            fileURLs: urls,
            contentHash: hash,
            sourceApp: sourceApp
        )

        var bytes: Int64 = 0
        for url in urls {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int64 {
                bytes += size
            }
        }
        item.totalSizeBytes = bytes

        saveAndRefresh()
        pruneIfNeeded()
        return item
    }

    // MARK: - Async Enrichment Updates

    func applyLinkMetadata(toItemWithID id: UUID, title: String?, previewImageData: Data?) {
        let request = ClipboardItem.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        guard let item = try? viewContext.fetch(request).first else { return }

        var changed = false
        if let title, !title.isEmpty, item.linkTitle != title {
            item.linkTitle = title
            changed = true
        }
        if let previewImageData, item.linkPreviewData == nil {
            item.linkPreviewData = previewImageData
            changed = true
        }
        if changed {
            try? viewContext.save()
            objectWillChange.send()
        }
    }

    func applyOCRText(toItemWithID id: UUID, ocrText: String) {
        let request = ClipboardItem.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        guard let item = try? viewContext.fetch(request).first else { return }

        item.ocrText = ocrText
        try? viewContext.save()
        objectWillChange.send()
    }

    // MARK: - Update

    func moveToTop(_ item: ClipboardItem) {
        item.lastUsedAt = Date()
        saveAndRefresh()
    }

    func togglePin(_ item: ClipboardItem) {
        item.isPinned.toggle()
        if !item.isPinned {
            item.pinboards = []
        }
        saveAndRefresh()
        fetchPinboards()
    }

    func renameItem(_ item: ClipboardItem, newTitle: String?) {
        let trimmed = newTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        item.customTitle = (trimmed?.isEmpty == false) ? trimmed : nil
        saveAndRefresh()
    }

    func updateTextContent(_ item: ClipboardItem, newText: String) {
        item.textContent = newText
        item.contentHash = computeHash(for: newText)
        item.lastUsedAt = Date()
        item.detectedColorHex = ColorParser.parse(newText)?.hex
        item.detectedURL = MetadataEnrichmentService.detectSingleURL(in: newText)?.absoluteString
        item.linkTitle = nil
        item.linkPreviewData = nil

        item.rtfData = nil
        if let contents = item.contents {
            for entry in contents where entry.type == NSPasteboard.PasteboardType.html.rawValue {
                viewContext.delete(entry)
            }
        }
        if item.itemType == .rtf {
            item.contentType = ClipboardItemType.text.rawValue
        }

        saveAndRefresh()

        if !persistenceController.isInMemory, let url = item.urlValue {
            MetadataEnrichmentService.shared.enrichLinkMetadata(
                for: item.id,
                url: url,
                historyManager: self
            )
        }
    }

    // MARK: - Delete

    func deleteItem(_ item: ClipboardItem) {
        viewContext.delete(item)
        saveAndRefresh()
        fetchPinboards()
        PasteStackManager.shared.pruneDeletedItems()
    }

    func deleteItems(at offsets: IndexSet) {
        for index in offsets {
            viewContext.delete(items[index])
        }
        saveAndRefresh()
        fetchPinboards()
        PasteStackManager.shared.pruneDeletedItems()
    }

    func clearAll() {
        deleteAll(predicate: NSPredicate(format: "isPinned == NO"))
    }

    func clearAllIncludingStarred() {
        deleteAll(predicate: nil)
    }

    private func deleteAll(predicate: NSPredicate?) {
        let request = ClipboardItem.fetchRequest()
        request.predicate = predicate

        do {
            for item in try viewContext.fetch(request) {
                viewContext.delete(item)
            }
        } catch {
            print("Failed to fetch items to clear: \(error)")
            lastError = .fetchFailed(error)
            return
        }

        saveAndRefresh()
        fetchPinboards()
        PasteStackManager.shared.pruneDeletedItems()
    }

    // MARK: - Private Helpers

    private func findItem(byHash hash: String) -> ClipboardItem? {
        let request = ClipboardItem.fetchRequest(byHash: hash)
        return try? viewContext.fetch(request).first
    }

    private func saveAndRefresh() {
        do {
            try viewContext.save()
            fetchItems()
        } catch {
            print("Failed to save context: \(error)")
            lastError = .saveFailed(error)
        }
    }

    private func savePinboardsAndRefresh() {
        do {
            try viewContext.save()
            fetchPinboards()
        } catch {
            print("Failed to save pinboards: \(error)")
            lastError = .saveFailed(error)
        }
    }

    func enforceHistoryLimit() {
        pruneIfNeeded()
    }

    private func pruneIfNeeded() {
        let unpinnedItems = items.filter { !$0.isPinned }

        if unpinnedItems.count > maxItems {
            let itemsToDelete = unpinnedItems.suffix(unpinnedItems.count - maxItems)
            for item in itemsToDelete {
                viewContext.delete(item)
            }
            saveAndRefresh()
        }
    }

    private func computeHash(for string: String) -> String {
        let data = Data(string.utf8)
        return computeHash(for: data)
    }

    private func computeHash(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Auto-Delete

    func startAutoDeleteTimer() {
        stopAutoDeleteTimer()

        SettingsManager.shared.$autoDeleteInterval
            .dropFirst()
            .sink { [weak self] _ in
                self?.performAutoDeleteIfEnabled()
            }
            .store(in: &cancellables)

        performAutoDeleteIfEnabled()

        autoDeleteTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.performAutoDeleteIfEnabled()
        }
    }

    func stopAutoDeleteTimer() {
        autoDeleteTimer?.invalidate()
        autoDeleteTimer = nil
    }

    private func performAutoDeleteIfEnabled() {
        guard let interval = SettingsManager.shared.autoDeleteInterval.timeInterval else {
            return
        }
        deleteExpiredItems(olderThan: interval)
    }

    func deleteExpiredItems(olderThan interval: TimeInterval) {
        let cutoffDate = Date().addingTimeInterval(-interval)

        let request = ClipboardItem.fetchRequest() as NSFetchRequest<ClipboardItem>
        request.predicate = NSPredicate(format: "isPinned == NO AND createdAt < %@", cutoffDate as NSDate)

        do {
            let expiredItems = try viewContext.fetch(request)
            for item in expiredItems {
                viewContext.delete(item)
            }
            if !expiredItems.isEmpty {
                try viewContext.save()
                fetchItems()
            }
        } catch {
            print("Failed to delete expired items: \(error)")
        }
    }
}

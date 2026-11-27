import CoreData
import Darwin
import os

struct PersistenceController {
    static let shared = PersistenceController()
    private static let sharedManagedObjectModel: NSManagedObjectModel = createManagedObjectModel()

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Pasto",
        category: "PersistenceController"
    )

    let container: NSPersistentContainer
    let isInMemory: Bool

    init(inMemory: Bool = false) {
        self.isInMemory = inMemory
        container = NSPersistentContainer(name: "Pasto", managedObjectModel: Self.sharedManagedObjectModel)

        let description = container.persistentStoreDescriptions.first
        if inMemory {
            description?.url = URL(fileURLWithPath: "/dev/null")
        } else {
            description?.url = Self.storeURL()
        }

        description?.shouldMigrateStoreAutomatically = true
        description?.shouldInferMappingModelAutomatically = true

        Self.loadStoreWithRecovery(container: container, inMemory: inMemory)

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    }

    private static func loadStoreWithRecovery(container: NSPersistentContainer, inMemory: Bool) {
        if let error = load(container) {
            logger.error("Failed to load Core Data store: \(error, privacy: .public)")

            guard !inMemory,
                  let storeURL = container.persistentStoreDescriptions.first?.url,
                  storeURL.path != "/dev/null" else {
                logger.fault("In-memory store failed to load; continuing without recovery.")
                return
            }

            do {
                try container.persistentStoreCoordinator.destroyPersistentStore(
                    at: storeURL, type: .sqlite, options: nil
                )
                logger.notice("Discarded unreadable store; recreating a fresh one.")
            } catch {
                logger.error("destroyPersistentStore failed: \(error as NSError, privacy: .public); removing files manually.")
                removeStoreFiles(at: storeURL)
            }

            if let retryError = load(container) {
                logger.fault("Recreated store still failed: \(retryError, privacy: .public). Falling back to in-memory store.")
                container.persistentStoreDescriptions.first?.url = URL(fileURLWithPath: "/dev/null")
                if let memError = load(container) {
                    logger.fault("In-memory fallback failed: \(memError, privacy: .public)")
                }
            }
        }
    }

    private static func load(_ container: NSPersistentContainer) -> NSError? {
        var loadError: NSError?
        container.loadPersistentStores { _, error in
            if let error = error as NSError? {
                loadError = error
            }
        }
        return loadError
    }

    private static func removeStoreFiles(at storeURL: URL) {
        let fileManager = FileManager.default
        let supportDir = storeURL.deletingLastPathComponent()
            .appendingPathComponent(".\(storeURL.deletingPathExtension().lastPathComponent)_SUPPORT", isDirectory: true)
        let targets = [
            storeURL,
            URL(fileURLWithPath: storeURL.path + "-wal"),
            URL(fileURLWithPath: storeURL.path + "-shm"),
            supportDir
        ]
        for url in targets {
            try? fileManager.removeItem(at: url)
        }
    }

    static func storeURL() -> URL {
        if let rawPtr = Darwin.getenv("PASTO_STORE_PATH") {
            let override = String(cString: rawPtr)
            if !override.isEmpty {
                let url = URL(fileURLWithPath: override)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                return url
            }
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appFolder = appSupport.appendingPathComponent("Pasto", isDirectory: true)
        try? FileManager.default.createDirectory(at: appFolder, withIntermediateDirectories: true)
        return appFolder.appendingPathComponent("Pasto.sqlite")
    }

    private static func makeAttribute(
        name: String,
        type: NSAttributeType,
        isOptional: Bool = true,
        defaultValue: Any? = nil,
        externalBinaryStorage: Bool = false
    ) -> NSAttributeDescription {
        let attr = NSAttributeDescription()
        attr.name = name
        attr.attributeType = type
        attr.isOptional = isOptional
        if let defaultValue {
            attr.defaultValue = defaultValue
        }
        if externalBinaryStorage {
            attr.allowsExternalBinaryDataStorage = true
        }
        return attr
    }

    private static func createManagedObjectModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        // Entities
        let clipboardItemEntity = NSEntityDescription()
        clipboardItemEntity.name = "ClipboardItem"
        clipboardItemEntity.managedObjectClassName = "ClipboardItem"

        let contentEntity = NSEntityDescription()
        contentEntity.name = "ClipboardItemContent"
        contentEntity.managedObjectClassName = "ClipboardItemContent"

        let pinboardEntity = NSEntityDescription()
        pinboardEntity.name = "Pinboard"
        pinboardEntity.managedObjectClassName = "Pinboard"

        // Core ClipboardItem attributes
        let idAttribute = makeAttribute(name: "id", type: .UUIDAttributeType, isOptional: false)
        let createdAtAttribute = makeAttribute(name: "createdAt", type: .dateAttributeType, isOptional: false)
        let contentTypeAttribute = makeAttribute(name: "contentType", type: .stringAttributeType, isOptional: false)
        let contentHashAttribute = makeAttribute(name: "contentHash", type: .stringAttributeType, isOptional: false)
        let textContentAttribute = makeAttribute(name: "textContent", type: .stringAttributeType)
        let rtfDataAttribute = makeAttribute(name: "rtfData", type: .binaryDataAttributeType)
        let imageDataAttribute = makeAttribute(name: "imageData", type: .binaryDataAttributeType, externalBinaryStorage: true)
        let thumbnailDataAttribute = makeAttribute(name: "thumbnailData", type: .binaryDataAttributeType)
        let fileURLsAttribute = makeAttribute(name: "fileURLsData", type: .binaryDataAttributeType)
        let isPinnedAttribute = makeAttribute(name: "isPinned", type: .booleanAttributeType, isOptional: false, defaultValue: false)
        let totalSizeBytesAttribute = makeAttribute(name: "totalSizeBytes", type: .integer64AttributeType, isOptional: false, defaultValue: 0)

        // Paste Enrichment attributes on ClipboardItem (all optional or defaulted for seamless migration)
        let sourceAppBundleIDAttr = makeAttribute(name: "sourceAppBundleID", type: .stringAttributeType)
        let sourceAppNameAttr = makeAttribute(name: "sourceAppName", type: .stringAttributeType)
        let sourceAppPathAttr = makeAttribute(name: "sourceAppPath", type: .stringAttributeType)
        let sourceAppColorHexAttr = makeAttribute(name: "sourceAppColorHex", type: .stringAttributeType)
        let customTitleAttr = makeAttribute(name: "customTitle", type: .stringAttributeType)
        let detectedColorHexAttr = makeAttribute(name: "detectedColorHex", type: .stringAttributeType)
        let detectedURLAttr = makeAttribute(name: "detectedURL", type: .stringAttributeType)
        let linkTitleAttr = makeAttribute(name: "linkTitle", type: .stringAttributeType)
        let linkPreviewDataAttr = makeAttribute(name: "linkPreviewData", type: .binaryDataAttributeType, externalBinaryStorage: true)
        let ocrTextAttr = makeAttribute(name: "ocrText", type: .stringAttributeType)
        let searchableTextAttr = makeAttribute(name: "searchableText", type: .stringAttributeType)
        let imageWidthAttr = makeAttribute(name: "imageWidth", type: .integer32AttributeType, isOptional: false, defaultValue: 0)
        let imageHeightAttr = makeAttribute(name: "imageHeight", type: .integer32AttributeType, isOptional: false, defaultValue: 0)
        let lastUsedAtAttr = makeAttribute(name: "lastUsedAt", type: .dateAttributeType)

        // ClipboardItemContent attributes
        let contentTypeAttr = makeAttribute(name: "type", type: .stringAttributeType, isOptional: false)
        let contentValueAttr = makeAttribute(name: "value", type: .binaryDataAttributeType, externalBinaryStorage: true)
        let contentOrderAttr = makeAttribute(name: "order", type: .integer16AttributeType, isOptional: false, defaultValue: 0)

        // Pinboard attributes
        let pinboardIDAttr = makeAttribute(name: "id", type: .UUIDAttributeType, isOptional: false)
        let pinboardNameAttr = makeAttribute(name: "name", type: .stringAttributeType, isOptional: false, defaultValue: "Pinboard")
        let pinboardColorAttr = makeAttribute(name: "colorHex", type: .stringAttributeType, isOptional: false, defaultValue: "#0A84FF")
        let pinboardOrderAttr = makeAttribute(name: "sortOrder", type: .integer16AttributeType, isOptional: false, defaultValue: 0)
        let pinboardCreatedAttr = makeAttribute(name: "createdAt", type: .dateAttributeType, isOptional: false)

        // Relationships: ClipboardItem <-> ClipboardItemContent
        let contentsRelationship = NSRelationshipDescription()
        contentsRelationship.name = "contents"
        contentsRelationship.destinationEntity = contentEntity
        contentsRelationship.isOptional = true
        contentsRelationship.deleteRule = .cascadeDeleteRule
        contentsRelationship.minCount = 0
        contentsRelationship.maxCount = 0

        let itemRelationship = NSRelationshipDescription()
        itemRelationship.name = "item"
        itemRelationship.destinationEntity = clipboardItemEntity
        itemRelationship.isOptional = false
        itemRelationship.deleteRule = .nullifyDeleteRule
        itemRelationship.minCount = 1
        itemRelationship.maxCount = 1

        contentsRelationship.inverseRelationship = itemRelationship
        itemRelationship.inverseRelationship = contentsRelationship

        // Relationships: ClipboardItem <-> Pinboard (Many-to-Many, nullify on delete so history stays intact)
        let itemPinboardsRel = NSRelationshipDescription()
        itemPinboardsRel.name = "pinboards"
        itemPinboardsRel.destinationEntity = pinboardEntity
        itemPinboardsRel.isOptional = true
        itemPinboardsRel.deleteRule = .nullifyDeleteRule
        itemPinboardsRel.minCount = 0
        itemPinboardsRel.maxCount = 0

        let pinboardItemsRel = NSRelationshipDescription()
        pinboardItemsRel.name = "items"
        pinboardItemsRel.destinationEntity = clipboardItemEntity
        pinboardItemsRel.isOptional = true
        pinboardItemsRel.deleteRule = .nullifyDeleteRule
        pinboardItemsRel.minCount = 0
        pinboardItemsRel.maxCount = 0

        itemPinboardsRel.inverseRelationship = pinboardItemsRel
        pinboardItemsRel.inverseRelationship = itemPinboardsRel

        clipboardItemEntity.properties = [
            idAttribute,
            createdAtAttribute,
            contentTypeAttribute,
            contentHashAttribute,
            textContentAttribute,
            rtfDataAttribute,
            imageDataAttribute,
            thumbnailDataAttribute,
            fileURLsAttribute,
            isPinnedAttribute,
            totalSizeBytesAttribute,
            sourceAppBundleIDAttr,
            sourceAppNameAttr,
            sourceAppPathAttr,
            sourceAppColorHexAttr,
            customTitleAttr,
            detectedColorHexAttr,
            detectedURLAttr,
            linkTitleAttr,
            linkPreviewDataAttr,
            ocrTextAttr,
            searchableTextAttr,
            imageWidthAttr,
            imageHeightAttr,
            lastUsedAtAttr,
            contentsRelationship,
            itemPinboardsRel
        ]

        contentEntity.properties = [
            contentTypeAttr,
            contentValueAttr,
            contentOrderAttr,
            itemRelationship
        ]

        pinboardEntity.properties = [
            pinboardIDAttr,
            pinboardNameAttr,
            pinboardColorAttr,
            pinboardOrderAttr,
            pinboardCreatedAttr,
            pinboardItemsRel
        ]

        model.entities = [clipboardItemEntity, contentEntity, pinboardEntity]
        return model
    }
}

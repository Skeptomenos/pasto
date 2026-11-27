import Darwin
import Foundation

// MARK: - Socket Path Discovery

public enum PastoSocketPaths {
    /// Resolves the Unix domain socket path for `Pasto.app` IPC.
    /// Honors `PASTO_SOCKET_PATH` when set (used for isolated testing).
    public nonisolated static func defaultSocketURL() -> URL {
        if let rawPtr = Darwin.getenv("PASTO_SOCKET_PATH") {
            let override = String(cString: rawPtr)
            if !override.isEmpty {
                return URL(fileURLWithPath: override)
            }
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appFolder = appSupport.appendingPathComponent("Pasto", isDirectory: true)
        try? FileManager.default.createDirectory(at: appFolder, withIntermediateDirectories: true)
        let candidate = appFolder.appendingPathComponent("pasto.sock")

        // sockaddr_un.sun_path on Darwin holds 104 bytes including NUL terminator
        if candidate.path.utf8.count < 100 {
            return candidate
        }
        return URL(fileURLWithPath: "/tmp/pasto-\(getuid()).sock")
    }
}

// MARK: - Shared DTOs

public struct PastoColorDTO: Codable, Equatable, Sendable {
    public let hex: String
    public let rgb: String
    public let hsl: String

    public nonisolated init(hex: String, rgb: String, hsl: String) {
        self.hex = hex
        self.rgb = rgb
        self.hsl = hsl
    }
}

public struct PastoPinboardDTO: Codable, Equatable, Sendable {
    public let index: Int
    public let id: String
    public let shortID: String
    public let name: String
    public let colorHex: String
    public let sortOrder: Int
    public let itemCount: Int

    public nonisolated init(
        index: Int,
        id: String,
        shortID: String,
        name: String,
        colorHex: String,
        sortOrder: Int,
        itemCount: Int
    ) {
        self.index = index
        self.id = id
        self.shortID = shortID
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.itemCount = itemCount
    }
}

public struct PastoItemDTO: Codable, Equatable, Sendable {
    public let index: Int
    public let id: String
    public let shortID: String
    public let kind: String
    public let contentType: String
    public let createdAt: Date
    public let customTitle: String?
    public let preview: String
    public let textContent: String?
    public let characterCount: Int
    public let totalSizeBytes: Int64
    public let isPinned: Bool
    public let pinboards: [String]
    public let sourceAppName: String?
    public let sourceAppBundleID: String?
    public let detectedURL: String?
    public let linkTitle: String?
    public let color: PastoColorDTO?
    public let imageWidth: Int?
    public let imageHeight: Int?
    public let ocrText: String?
    public let filePaths: [String]?
    public let formats: [String]?

    public nonisolated init(
        index: Int,
        id: String,
        shortID: String,
        kind: String,
        contentType: String,
        createdAt: Date,
        customTitle: String?,
        preview: String,
        textContent: String?,
        characterCount: Int,
        totalSizeBytes: Int64,
        isPinned: Bool,
        pinboards: [String],
        sourceAppName: String?,
        sourceAppBundleID: String?,
        detectedURL: String?,
        linkTitle: String?,
        color: PastoColorDTO?,
        imageWidth: Int?,
        imageHeight: Int?,
        ocrText: String?,
        filePaths: [String]?,
        formats: [String]? = nil
    ) {
        self.index = index
        self.id = id
        self.shortID = shortID
        self.kind = kind
        self.contentType = contentType
        self.createdAt = createdAt
        self.customTitle = customTitle
        self.preview = preview
        self.textContent = textContent
        self.characterCount = characterCount
        self.totalSizeBytes = totalSizeBytes
        self.isPinned = isPinned
        self.pinboards = pinboards
        self.sourceAppName = sourceAppName
        self.sourceAppBundleID = sourceAppBundleID
        self.detectedURL = detectedURL
        self.linkTitle = linkTitle
        self.color = color
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.ocrText = ocrText
        self.filePaths = filePaths
        self.formats = formats
    }
}

public struct PastoStatusDTO: Codable, Equatable, Sendable {
    public let backendMode: String
    public let appRunning: Bool
    public let isPaused: Bool
    public let plainTextMode: Bool
    public let compactMode: Bool
    public let accessibilityTrusted: Bool
    public let itemCount: Int
    public let pinnedCount: Int
    public let pinboardCount: Int
    public let stackActive: Bool
    public let stackCount: Int
    public let storePath: String
    public let socketPath: String
    public let mcpHTTPEndpoint: String?

    public nonisolated init(
        backendMode: String,
        appRunning: Bool,
        isPaused: Bool,
        plainTextMode: Bool,
        compactMode: Bool,
        accessibilityTrusted: Bool,
        itemCount: Int,
        pinnedCount: Int,
        pinboardCount: Int,
        stackActive: Bool,
        stackCount: Int,
        storePath: String,
        socketPath: String,
        mcpHTTPEndpoint: String? = nil
    ) {
        self.backendMode = backendMode
        self.appRunning = appRunning
        self.isPaused = isPaused
        self.plainTextMode = plainTextMode
        self.compactMode = compactMode
        self.accessibilityTrusted = accessibilityTrusted
        self.itemCount = itemCount
        self.pinnedCount = pinnedCount
        self.pinboardCount = pinboardCount
        self.stackActive = stackActive
        self.stackCount = stackCount
        self.storePath = storePath
        self.socketPath = socketPath
        self.mcpHTTPEndpoint = mcpHTTPEndpoint
    }
}

public struct PastoStackDTO: Codable, Equatable, Sendable {
    public let isActive: Bool
    public let items: [PastoItemDTO]

    public nonisolated init(isActive: Bool, items: [PastoItemDTO]) {
        self.isActive = isActive
        self.items = items
    }
}

// MARK: - IPC Request & Response

public enum PastoCommand: String, Codable, Sendable {
    case status
    case list
    case search
    case get
    case addText
    case addImage
    case addFiles
    case copy
    case paste
    case pin
    case unpin
    case rename
    case delete
    case clear
    case pinboardsList
    case pinboardCreate
    case pinboardRename
    case pinboardColor
    case pinboardDelete
    case stackStatus
    case stackPush
    case stackPop
    case stackPasteAll
    case stackUndo
    case stackClear
    case stackReverse
    case stackStart
    case stackStop
    case pause
    case resume
    case openDrawer
    case closeDrawer
}

public struct PastoIPCRequest: Codable, Equatable, Sendable {
    public var command: PastoCommand
    public var query: String?
    public var targets: [String]?
    public var text: String?
    public var title: String?
    public var clearTitle: Bool?
    public var pinboard: String?
    public var createPinboardIfMissing: Bool?
    public var color: String?
    public var filePaths: [String]?
    public var imagePath: String?
    public var kindFilter: String?
    public var appFilter: String?
    public var sinceFilter: String?
    public var pinnedOnly: Bool?
    public var limit: Int?
    public var plainText: Bool?
    public var noClipboard: Bool?
    public var includePinned: Bool?
    public var targetApp: String?
    public var includeRawData: Bool?
    public var pasteOnPop: Bool?
    public var uti: String?
    public var separator: String?

    public nonisolated init(
        command: PastoCommand,
        query: String? = nil,
        targets: [String]? = nil,
        text: String? = nil,
        title: String? = nil,
        clearTitle: Bool? = nil,
        pinboard: String? = nil,
        createPinboardIfMissing: Bool? = nil,
        color: String? = nil,
        filePaths: [String]? = nil,
        imagePath: String? = nil,
        kindFilter: String? = nil,
        appFilter: String? = nil,
        sinceFilter: String? = nil,
        pinnedOnly: Bool? = nil,
        limit: Int? = nil,
        plainText: Bool? = nil,
        noClipboard: Bool? = nil,
        includePinned: Bool? = nil,
        targetApp: String? = nil,
        includeRawData: Bool? = nil,
        pasteOnPop: Bool? = nil,
        uti: String? = nil,
        separator: String? = nil
    ) {
        self.command = command
        self.query = query
        self.targets = targets
        self.text = text
        self.title = title
        self.clearTitle = clearTitle
        self.pinboard = pinboard
        self.createPinboardIfMissing = createPinboardIfMissing
        self.color = color
        self.filePaths = filePaths
        self.imagePath = imagePath
        self.kindFilter = kindFilter
        self.appFilter = appFilter
        self.sinceFilter = sinceFilter
        self.pinnedOnly = pinnedOnly
        self.limit = limit
        self.plainText = plainText
        self.noClipboard = noClipboard
        self.includePinned = includePinned
        self.targetApp = targetApp
        self.includeRawData = includeRawData
        self.pasteOnPop = pasteOnPop
        self.uti = uti
        self.separator = separator
    }
}

public struct PastoIPCResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String?
    public var error: String?
    public var status: PastoStatusDTO?
    public var item: PastoItemDTO?
    public var items: [PastoItemDTO]?
    public var pinboard: PastoPinboardDTO?
    public var pinboards: [PastoPinboardDTO]?
    public var stack: PastoStackDTO?
    public var rawImageBase64: String?
    public var rawDataBase64: String?
    public var rawDataUTI: String?

    public nonisolated init(
        ok: Bool,
        message: String? = nil,
        error: String? = nil,
        status: PastoStatusDTO? = nil,
        item: PastoItemDTO? = nil,
        items: [PastoItemDTO]? = nil,
        pinboard: PastoPinboardDTO? = nil,
        pinboards: [PastoPinboardDTO]? = nil,
        stack: PastoStackDTO? = nil,
        rawImageBase64: String? = nil,
        rawDataBase64: String? = nil,
        rawDataUTI: String? = nil
    ) {
        self.ok = ok
        self.message = message
        self.error = error
        self.status = status
        self.item = item
        self.items = items
        self.pinboard = pinboard
        self.pinboards = pinboards
        self.stack = stack
        self.rawImageBase64 = rawImageBase64
        self.rawDataBase64 = rawDataBase64
        self.rawDataUTI = rawDataUTI
    }

    public nonisolated static func failure(_ message: String) -> PastoIPCResponse {
        PastoIPCResponse(ok: false, error: message)
    }
}

// MARK: - JSON Codec Helpers

public enum PastoIPCCodec {
    public nonisolated static func makeEncoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if pretty {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        return encoder
    }

    public nonisolated static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

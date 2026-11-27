import AppKit
import CoreData
import CoreGraphics
import Foundation

@MainActor
final class PastoCommandExecutor {
    private enum LookupResult<T> {
        case success(T)
        case failure(String)
    }

    let historyManager: ClipboardHistoryManager
    let pasteStackManager: PasteStackManager
    let clipboardMonitor: ClipboardMonitor?
    let pasteboard: NSPasteboard
    let backendMode: String
    let socketPath: String
    let storePath: String
    var targetAppProvider: (() -> NSRunningApplication?)?
    var drawerControl: ((Bool) -> Void)?

    private static let cliSourceApp = SourceAppInfo(
        bundleID: "com.pasto.cli",
        name: "Pasto CLI",
        bundlePath: nil,
        colorHex: "#0A84FF"
    )

    init(
        historyManager: ClipboardHistoryManager,
        pasteStackManager: PasteStackManager = .shared,
        clipboardMonitor: ClipboardMonitor? = nil,
        pasteboard: NSPasteboard = .general,
        backendMode: String = "ipc",
        socketPath: String = PastoSocketPaths.defaultSocketURL().path,
        storePath: String = PersistenceController.storeURL().path,
        targetAppProvider: (() -> NSRunningApplication?)? = nil,
        drawerControl: ((Bool) -> Void)? = nil
    ) {
        self.historyManager = historyManager
        self.pasteStackManager = pasteStackManager
        self.clipboardMonitor = clipboardMonitor
        self.pasteboard = pasteboard
        self.backendMode = backendMode
        self.socketPath = socketPath
        self.storePath = storePath
        self.targetAppProvider = targetAppProvider
        self.drawerControl = drawerControl
    }

    func execute(_ request: PastoIPCRequest) -> PastoIPCResponse {
        // Refresh from store so any offline CLI mutations are visible immediately
        historyManager.fetchItems()
        historyManager.fetchPinboards()

        switch request.command {
        case .status:
            return handleStatus()
        case .list, .search:
            return handleListOrSearch(request)
        case .get:
            return handleGet(request)
        case .addText:
            return handleAddText(request)
        case .addImage:
            return handleAddImage(request)
        case .addFiles:
            return handleAddFiles(request)
        case .copy:
            return handleCopy(request)
        case .paste:
            return handlePaste(request)
        case .pin:
            return handlePin(request)
        case .unpin:
            return handleUnpin(request)
        case .rename:
            return handleRename(request)
        case .delete:
            return handleDelete(request)
        case .clear:
            return handleClear(request)
        case .pinboardsList:
            return handlePinboardsList()
        case .pinboardCreate:
            return handlePinboardCreate(request)
        case .pinboardRename:
            return handlePinboardRename(request)
        case .pinboardColor:
            return handlePinboardColor(request)
        case .pinboardDelete:
            return handlePinboardDelete(request)
        case .stackStatus:
            return handleStackStatus()
        case .stackPush:
            return handleStackPush(request)
        case .stackPop:
            return handleStackPop(request)
        case .stackPasteAll:
            return handleStackPasteAll(request)
        case .stackUndo:
            guard pasteStackManager.canUndo else {
                return .failure("Nothing to undo in Paste Stack")
            }
            pasteStackManager.undo()
            return PastoIPCResponse(ok: true, message: "Restored last Paste Stack item", stack: makeStackDTO())
        case .stackClear:
            pasteStackManager.clear()
            return PastoIPCResponse(ok: true, message: "Cleared Paste Stack", stack: makeStackDTO())
        case .stackReverse:
            pasteStackManager.reverseOrder()
            return PastoIPCResponse(ok: true, message: "Reversed Paste Stack order", stack: makeStackDTO())
        case .stackStart:
            pasteStackManager.startStack()
            return PastoIPCResponse(ok: true, message: "Started Paste Stack", stack: makeStackDTO())
        case .stackStop:
            pasteStackManager.stopStack()
            return PastoIPCResponse(ok: true, message: "Stopped Paste Stack", stack: makeStackDTO())
        case .pause:
            if let monitor = clipboardMonitor {
                monitor.isPaused = true
            } else {
                SettingsManager.shared.isPaused = true
            }
            return PastoIPCResponse(ok: true, message: "Paused clipboard capture", status: makeStatusDTO())
        case .resume:
            if let monitor = clipboardMonitor {
                monitor.isPaused = false
            } else {
                SettingsManager.shared.isPaused = false
            }
            return PastoIPCResponse(ok: true, message: "Resumed clipboard capture", status: makeStatusDTO())
        case .openDrawer:
            guard let drawerControl else {
                return .failure("Pasto.app is not running; start Pasto.app to open the drawer")
            }
            drawerControl(true)
            return PastoIPCResponse(ok: true, message: "Opened Pasto drawer")
        case .closeDrawer:
            drawerControl?(false)
            return PastoIPCResponse(ok: true, message: "Closed Pasto drawer")
        }
    }

    // MARK: - Handlers

    private func handleStatus() -> PastoIPCResponse {
        PastoIPCResponse(ok: true, status: makeStatusDTO())
    }

    private func handleListOrSearch(_ request: PastoIPCRequest) -> PastoIPCResponse {
        let globalIndexByID = makeGlobalIndexMap()

        var candidates: [ClipboardItem]
        if let q = request.query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            let fetchReq = ClipboardItem.searchFetchRequest(query: q)
            candidates = (try? historyManager.viewContext.fetch(fetchReq)) ?? []
        } else {
            candidates = historyManager.items
        }

        if let pinboardRef = request.pinboard, !pinboardRef.isEmpty {
            switch resolvePinboard(pinboardRef) {
            case .success(let board):
                candidates = candidates.filter { ($0.pinboards ?? []).contains(board) }
            case .failure(let err):
                return .failure(err)
            }
        }

        if request.pinnedOnly == true {
            candidates = candidates.filter(\.isPinned)
        }

        if let kindStr = request.kindFilter?.lowercased(), !kindStr.isEmpty {
            guard let kind = PasteCardKind(rawValue: kindStr) else {
                let valid = PasteCardKind.allCases.map(\.rawValue).joined(separator: ", ")
                return .failure("Unknown card kind '\(kindStr)'. Valid kinds: \(valid)")
            }
            candidates = candidates.filter { $0.cardKind == kind }
        }

        if let appQuery = request.appFilter?.trimmingCharacters(in: .whitespacesAndNewlines), !appQuery.isEmpty {
            let needle = appQuery.lowercased()
            candidates = candidates.filter { item in
                let nameMatch = item.sourceAppName?.lowercased().contains(needle) ?? false
                let bundleMatch = item.sourceAppBundleID?.lowercased().contains(needle) ?? false
                return nameMatch || bundleMatch
            }
        }

        if let sinceRaw = request.sinceFilter?.lowercased(), !sinceRaw.isEmpty {
            guard let dateFilter = parseDateFilter(sinceRaw) else {
                return .failure("Unknown --since filter '\(sinceRaw)'. Use: today, yesterday, week, month")
            }
            candidates = candidates.filter { dateFilter.matches($0.createdAt) }
        }

        let limit = request.limit ?? 25
        if limit > 0 && candidates.count > limit {
            candidates = Array(candidates.prefix(limit))
        }

        let dtos = candidates.enumerated().map { offset, item in
            makeItemDTO(item, index: globalIndexByID[item.id] ?? (offset + 1))
        }
        return PastoIPCResponse(ok: true, items: dtos)
    }

    private func handleGet(_ request: PastoIPCRequest) -> PastoIPCResponse {
        let ref = request.targets?.first ?? "1"
        switch resolveItem(ref) {
        case .failure(let err):
            return .failure(err)
        case .success(let (item, idx)):
            if let uti = request.uti?.trimmingCharacters(in: .whitespacesAndNewlines), !uti.isEmpty {
                guard let extracted = item.rawData(forUTI: uti) else {
                    let available = item.availableFormatBadges.map(\.uti).joined(separator: ", ")
                    return .failure("Format '\(uti)' not stored on item \(shortID(for: item.id)). Available: \(available)")
                }
                return PastoIPCResponse(
                    ok: true,
                    item: makeItemDTO(item, index: idx),
                    rawDataBase64: extracted.data.base64EncodedString(),
                    rawDataUTI: extracted.uti
                )
            }

            let rawBase64: String?
            if request.includeRawData == true, item.itemType == .image {
                rawBase64 = item.imageData?.base64EncodedString()
            } else {
                rawBase64 = nil
            }
            return PastoIPCResponse(
                ok: true,
                item: makeItemDTO(item, index: idx),
                rawImageBase64: rawBase64
            )
        }
    }

    private func handleAddText(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let text = request.text, !text.isEmpty else {
            return .failure("Cannot add empty text")
        }

        let resolvedBoard: Pinboard?
        if let boardRef = request.pinboard, !boardRef.isEmpty {
            switch resolveOrCreatePinboard(boardRef, allowCreate: request.createPinboardIfMissing == true, colorRaw: request.color) {
            case .success(let board):
                resolvedBoard = board
            case .failure(let err):
                return .failure(err)
            }
        } else {
            resolvedBoard = nil
        }

        guard let item = historyManager.addTextItem(text, rtfData: nil, sourceApp: Self.cliSourceApp) else {
            return .failure("Failed to store text item")
        }

        if let title = request.title {
            historyManager.renameItem(item, newTitle: title)
        }
        if let board = resolvedBoard {
            historyManager.addItem(item, to: board)
        }

        if request.noClipboard != true {
            PasteHelper.writeToClipboard(
                item: item,
                pasteboard: pasteboard,
                asPlainText: request.plainText ?? true
            )
        }

        let idx = makeGlobalIndexMap()[item.id] ?? 1
        return PastoIPCResponse(
            ok: true,
            message: "Added text item (\(text.count) chars)",
            item: makeItemDTO(item, index: idx)
        )
    }

    private func handleAddImage(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let imagePath = request.imagePath, !imagePath.isEmpty else {
            return .failure("Missing image file path")
        }
        let expanded = (imagePath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .failure("Image file not found: \(url.path)")
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty, NSImage(data: data) != nil else {
            return .failure("Invalid or unreadable image file: \(url.path)")
        }

        let resolvedBoard: Pinboard?
        if let boardRef = request.pinboard, !boardRef.isEmpty {
            switch resolveOrCreatePinboard(boardRef, allowCreate: request.createPinboardIfMissing == true, colorRaw: request.color) {
            case .success(let board):
                resolvedBoard = board
            case .failure(let err):
                return .failure(err)
            }
        } else {
            resolvedBoard = nil
        }

        let thumb = ThumbnailGenerator.generateThumbnail(from: data, maxSize: Constants.cardThumbnailMaxSize)
        let item = historyManager.addImageItem(imageData: data, thumbnailData: thumb, sourceApp: Self.cliSourceApp)

        // When running in one-shot fallback mode, persist OCR synchronously before process exit
        if backendMode != "ipc", let ocr = MetadataEnrichmentService.recognizeText(in: data) {
            historyManager.applyOCRText(toItemWithID: item.id, ocrText: ocr)
        }

        if let title = request.title {
            historyManager.renameItem(item, newTitle: title)
        }
        if let board = resolvedBoard {
            historyManager.addItem(item, to: board)
        }

        if request.noClipboard != true {
            PasteHelper.writeToClipboard(item: item, pasteboard: pasteboard, asPlainText: false)
        }

        let idx = makeGlobalIndexMap()[item.id] ?? 1
        return PastoIPCResponse(
            ok: true,
            message: "Added image item (\(url.lastPathComponent))",
            item: makeItemDTO(item, index: idx)
        )
    }

    private func handleAddFiles(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let rawPaths = request.filePaths, !rawPaths.isEmpty else {
            return .failure("No file paths provided")
        }

        var urls: [URL] = []
        for p in rawPaths {
            let expanded = (p as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else {
                return .failure("File not found: \(url.path)")
            }
            urls.append(url)
        }

        let resolvedBoard: Pinboard?
        if let boardRef = request.pinboard, !boardRef.isEmpty {
            switch resolveOrCreatePinboard(boardRef, allowCreate: request.createPinboardIfMissing == true, colorRaw: request.color) {
            case .success(let board):
                resolvedBoard = board
            case .failure(let err):
                return .failure(err)
            }
        } else {
            resolvedBoard = nil
        }

        let item = historyManager.addFileItem(urls: urls, sourceApp: Self.cliSourceApp)

        if let title = request.title {
            historyManager.renameItem(item, newTitle: title)
        }
        if let board = resolvedBoard {
            historyManager.addItem(item, to: board)
        }

        if request.noClipboard != true {
            PasteHelper.writeToClipboard(item: item, pasteboard: pasteboard, asPlainText: false)
        }

        let idx = makeGlobalIndexMap()[item.id] ?? 1
        return PastoIPCResponse(
            ok: true,
            message: "Added \(urls.count) file(s)",
            item: makeItemDTO(item, index: idx)
        )
    }

    private func handleCopy(_ request: PastoIPCRequest) -> PastoIPCResponse {
        let ref = request.targets?.first ?? "1"
        switch resolveItem(ref) {
        case .failure(let err):
            return .failure(err)
        case .success(let (item, _)):
            let asPlain = request.plainText ?? SettingsManager.shared.plainTextMode
            PasteHelper.writeToClipboard(item: item, pasteboard: pasteboard, asPlainText: asPlain)
            historyManager.moveToTop(item)
            return PastoIPCResponse(
                ok: true,
                message: "Copied item \(shortID(for: item.id)) to clipboard",
                item: makeItemDTO(item, index: 1)
            )
        }
    }

    private func handlePaste(_ request: PastoIPCRequest) -> PastoIPCResponse {
        let ref = request.targets?.first ?? "1"
        switch resolveItem(ref) {
        case .failure(let err):
            return .failure(err)
        case .success(let (item, _)):
            let asPlain = request.plainText ?? SettingsManager.shared.plainTextMode
            PasteHelper.writeToClipboard(item: item, pasteboard: pasteboard, asPlainText: asPlain)
            historyManager.moveToTop(item)
            drawerControl?(false)

            guard AccessibilityHelper.hasPermission else {
                return PastoIPCResponse(
                    ok: false,
                    error: "Copied item to clipboard, but Accessibility permission is required to simulate ⌘V paste. Enable Pasto in System Settings → Privacy & Security → Accessibility.",
                    item: makeItemDTO(item, index: 1)
                )
            }

            let explicitTarget: NSRunningApplication?
            if let appQuery = request.targetApp?.trimmingCharacters(in: .whitespacesAndNewlines), !appQuery.isEmpty {
                let needle = appQuery.lowercased()
                explicitTarget = NSWorkspace.shared.runningApplications.first { app in
                    (app.localizedName?.lowercased() == needle)
                        || (app.bundleIdentifier?.lowercased() == needle)
                        || (app.localizedName?.lowercased().contains(needle) == true)
                }
                if explicitTarget == nil {
                    return .failure("Target application '\(appQuery)' is not currently running")
                }
            } else {
                explicitTarget = targetAppProvider?()
            }

            triggerPasteKeystroke(targetApp: explicitTarget)

            return PastoIPCResponse(
                ok: true,
                message: "Pasted item \(shortID(for: item.id))",
                item: makeItemDTO(item, index: 1)
            )
        }
    }

    private func handlePin(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let ref = request.targets?.first else {
            return .failure("Missing item target to pin")
        }
        switch resolveItem(ref) {
        case .failure(let err):
            return .failure(err)
        case .success(let (item, idx)):
            if let boardRef = request.pinboard, !boardRef.isEmpty {
                switch resolveOrCreatePinboard(boardRef, allowCreate: request.createPinboardIfMissing == true, colorRaw: request.color) {
                case .failure(let err):
                    return .failure(err)
                case .success(let board):
                    historyManager.addItem(item, to: board)
                    return PastoIPCResponse(
                        ok: true,
                        message: "Pinned item \(shortID(for: item.id)) to '\(board.name)'",
                        item: makeItemDTO(item, index: idx)
                    )
                }
            } else {
                if !item.isPinned {
                    historyManager.togglePin(item)
                }
                return PastoIPCResponse(
                    ok: true,
                    message: "Pinned item \(shortID(for: item.id))",
                    item: makeItemDTO(item, index: idx)
                )
            }
        }
    }

    private func handleUnpin(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let ref = request.targets?.first else {
            return .failure("Missing item target to unpin")
        }
        switch resolveItem(ref) {
        case .failure(let err):
            return .failure(err)
        case .success(let (item, idx)):
            if let boardRef = request.pinboard, !boardRef.isEmpty {
                switch resolvePinboard(boardRef) {
                case .failure(let err):
                    return .failure(err)
                case .success(let board):
                    historyManager.removeItem(item, from: board)
                    return PastoIPCResponse(
                        ok: true,
                        message: "Removed item \(shortID(for: item.id)) from '\(board.name)'",
                        item: makeItemDTO(item, index: idx)
                    )
                }
            } else {
                if item.isPinned {
                    historyManager.togglePin(item)
                }
                return PastoIPCResponse(
                    ok: true,
                    message: "Unpinned item \(shortID(for: item.id))",
                    item: makeItemDTO(item, index: idx)
                )
            }
        }
    }

    private func handleRename(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let ref = request.targets?.first else {
            return .failure("Missing item target to rename")
        }
        switch resolveItem(ref) {
        case .failure(let err):
            return .failure(err)
        case .success(let (item, idx)):
            let newTitle = (request.clearTitle == true) ? nil : request.title
            historyManager.renameItem(item, newTitle: newTitle)
            let summary = item.customTitle.map { "Renamed item \(shortID(for: item.id)) to '\($0)'" }
                ?? "Cleared custom title on item \(shortID(for: item.id))"
            return PastoIPCResponse(
                ok: true,
                message: summary,
                item: makeItemDTO(item, index: idx)
            )
        }
    }

    private func handleDelete(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let refs = request.targets, !refs.isEmpty else {
            return .failure("Specify at least one item target to delete")
        }
        var toDelete: [ClipboardItem] = []
        var seen = Set<UUID>()
        for ref in refs {
            switch resolveItem(ref) {
            case .failure(let err):
                return .failure(err)
            case .success(let (item, _)):
                if seen.insert(item.id).inserted {
                    toDelete.append(item)
                }
            }
        }
        for item in toDelete {
            historyManager.deleteItem(item)
        }
        return PastoIPCResponse(ok: true, message: "Deleted \(toDelete.count) item(s)")
    }

    private func handleClear(_ request: PastoIPCRequest) -> PastoIPCResponse {
        if request.includePinned == true {
            historyManager.clearAllIncludingStarred()
            return PastoIPCResponse(ok: true, message: "Cleared all clipboard history (including pinned items)")
        } else {
            historyManager.clearAll()
            return PastoIPCResponse(ok: true, message: "Cleared unpinned clipboard history")
        }
    }

    // MARK: - Pinboard Handlers

    private func handlePinboardsList() -> PastoIPCResponse {
        let dtos = historyManager.pinboards.enumerated().map { idx, board in
            makePinboardDTO(board, index: idx + 1)
        }
        return PastoIPCResponse(ok: true, pinboards: dtos)
    }

    private func handlePinboardCreate(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let name = request.title?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return .failure("Pinboard name cannot be empty")
        }
        let colorHex: String
        switch resolveColorHex(request.color) {
        case .success(let hex): colorHex = hex
        case .failure(let err): return .failure(err)
        }

        let board = historyManager.createPinboard(name: name, colorHex: colorHex)
        let idx = (historyManager.pinboards.firstIndex(of: board) ?? 0) + 1
        return PastoIPCResponse(
            ok: true,
            message: "Created Pinboard '\(board.name)' (\(board.colorHex))",
            pinboard: makePinboardDTO(board, index: idx)
        )
    }

    private func handlePinboardRename(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let boardRef = request.pinboard, !boardRef.isEmpty else {
            return .failure("Missing target Pinboard")
        }
        guard let newName = request.title?.trimmingCharacters(in: .whitespacesAndNewlines), !newName.isEmpty else {
            return .failure("New Pinboard name cannot be empty")
        }
        switch resolvePinboard(boardRef) {
        case .failure(let err):
            return .failure(err)
        case .success(let board):
            let oldName = board.name
            historyManager.renamePinboard(board, newName: newName)
            let idx = (historyManager.pinboards.firstIndex(of: board) ?? 0) + 1
            return PastoIPCResponse(
                ok: true,
                message: "Renamed Pinboard '\(oldName)' to '\(board.name)'",
                pinboard: makePinboardDTO(board, index: idx)
            )
        }
    }

    private func handlePinboardColor(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let boardRef = request.pinboard, !boardRef.isEmpty else {
            return .failure("Missing target Pinboard")
        }
        switch (resolvePinboard(boardRef), resolveColorHex(request.color)) {
        case (.failure(let err), _), (_, .failure(let err)):
            return .failure(err)
        case (.success(let board), .success(let hex)):
            historyManager.updatePinboardColor(board, colorHex: hex)
            let idx = (historyManager.pinboards.firstIndex(of: board) ?? 0) + 1
            return PastoIPCResponse(
                ok: true,
                message: "Updated Pinboard '\(board.name)' color to \(hex)",
                pinboard: makePinboardDTO(board, index: idx)
            )
        }
    }

    private func handlePinboardDelete(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let boardRef = request.pinboard, !boardRef.isEmpty else {
            return .failure("Missing target Pinboard to delete")
        }
        switch resolvePinboard(boardRef) {
        case .failure(let err):
            return .failure(err)
        case .success(let board):
            let name = board.name
            historyManager.deletePinboard(board)
            return PastoIPCResponse(ok: true, message: "Deleted Pinboard '\(name)'")
        }
    }

    // MARK: - Paste Stack Handlers

    private func handleStackStatus() -> PastoIPCResponse {
        PastoIPCResponse(ok: true, stack: makeStackDTO())
    }

    private func handleStackPush(_ request: PastoIPCRequest) -> PastoIPCResponse {
        let refs = (request.targets?.isEmpty == false) ? request.targets! : ["1"]
        var resolved: [ClipboardItem] = []
        for ref in refs {
            switch resolveItem(ref) {
            case .failure(let err):
                return .failure(err)
            case .success(let (item, _)):
                resolved.append(item)
            }
        }
        if !pasteStackManager.isActive {
            pasteStackManager.startStack(with: resolved)
        } else {
            for item in resolved {
                pasteStackManager.enqueue(item)
            }
        }
        return PastoIPCResponse(
            ok: true,
            message: "Queued \(resolved.count) item(s) onto Paste Stack",
            stack: makeStackDTO()
        )
    }

    private func handleStackPop(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard let popped = pasteStackManager.popNext() else {
            return .failure("Paste Stack is empty")
        }
        let asPlain = request.plainText ?? SettingsManager.shared.plainTextMode
        PasteHelper.writeToClipboard(item: popped, pasteboard: pasteboard, asPlainText: asPlain)

        if request.pasteOnPop == true {
            guard AccessibilityHelper.hasPermission else {
                return PastoIPCResponse(
                    ok: false,
                    error: "Popped item to clipboard, but Accessibility permission is required to simulate ⌘V.",
                    item: makeItemDTO(popped, index: 1),
                    stack: makeStackDTO()
                )
            }
            triggerPasteKeystroke(targetApp: targetAppProvider?())
        }

        return PastoIPCResponse(
            ok: true,
            message: "Popped item \(shortID(for: popped.id)) from Paste Stack",
            item: makeItemDTO(popped, index: 1),
            stack: makeStackDTO()
        )
    }

    private func handleStackPasteAll(_ request: PastoIPCRequest) -> PastoIPCResponse {
        guard !pasteStackManager.items.isEmpty else {
            return .failure("Paste Stack is empty")
        }
        let parts = pasteStackManager.items.map(\.displayText)
        let sepRaw = request.separator ?? "newline"
        let joined: String
        if let preset = PasteStackJoinSeparator(rawValue: sepRaw.lowercased()) {
            joined = preset.join(parts)
        } else {
            let unescaped = sepRaw
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\t", with: "\t")
            joined = parts.joined(separator: unescaped)
        }

        pasteStackManager.clear()
        PasteHelper.writePlainText(joined, to: pasteboard)

        if request.pasteOnPop == true {
            guard AccessibilityHelper.hasPermission else {
                return PastoIPCResponse(
                    ok: false,
                    error: "Joined Paste Stack onto clipboard, but Accessibility permission is required to simulate ⌘V.",
                    stack: makeStackDTO()
                )
            }
            triggerPasteKeystroke(targetApp: targetAppProvider?())
        }

        return PastoIPCResponse(
            ok: true,
            message: "Joined \(parts.count) Paste Stack items (\(joined.count) chars)",
            stack: makeStackDTO()
        )
    }

    // MARK: - Resolution & Formatting Helpers

    private func makeGlobalIndexMap() -> [UUID: Int] {
        var map: [UUID: Int] = [:]
        map.reserveCapacity(historyManager.items.count)
        for (idx, item) in historyManager.items.enumerated() {
            map[item.id] = idx + 1
        }
        return map
    }

    private func resolveItem(_ rawRef: String) -> LookupResult<(ClipboardItem, Int)> {
        let ref = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = historyManager.items
        guard !items.isEmpty else {
            return .failure("Clipboard history is empty")
        }

        let lower = ref.lowercased()
        if lower == "latest" || lower == "last" || lower == "head" {
            return .success((items[0], 1))
        }

        let indexCandidate = lower.hasPrefix("@") ? String(lower.dropFirst()) : lower
        if indexCandidate.count <= 5, let n = Int(indexCandidate), indexCandidate.allSatisfy(\.isNumber) {
            guard n >= 1 && n <= items.count else {
                return .failure("History index \(n) is out of range (1..\(items.count))")
            }
            return .success((items[n - 1], n))
        }

        if let uuid = UUID(uuidString: ref),
           let idx = items.firstIndex(where: { $0.id == uuid }) {
            return .success((items[idx], idx + 1))
        }

        let cleanNeedle = lower.replacingOccurrences(of: "-", with: "")
        guard cleanNeedle.count >= 4 else {
            return .failure("No clipboard item matching '\(ref)' (use 1-based index, 'latest', 4+ char ID prefix, or full UUID)")
        }

        let matches = items.enumerated().filter { _, item in
            let compact = item.id.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
            return compact.hasPrefix(cleanNeedle) || item.id.uuidString.lowercased().hasPrefix(lower)
        }

        if matches.count == 1 {
            return .success((matches[0].element, matches[0].offset + 1))
        } else if matches.count > 1 {
            return .failure("Ambiguous ID prefix '\(ref)' matches \(matches.count) items; provide more characters")
        }
        return .failure("No clipboard item matching '\(ref)'")
    }

    private func resolvePinboard(_ rawRef: String) -> LookupResult<Pinboard> {
        let ref = rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
        let boards = historyManager.pinboards
        guard !boards.isEmpty else {
            return .failure("No Pinboards exist yet (create one with `pasto pinboards create <name>`)")
        }

        if let exactName = boards.first(where: { $0.name.caseInsensitiveCompare(ref) == .orderedSame }) {
            return .success(exactName)
        }

        if let uuid = UUID(uuidString: ref), let byUUID = boards.first(where: { $0.id == uuid }) {
            return .success(byUUID)
        }

        let lower = ref.lowercased()
        let indexCandidate = lower.hasPrefix("@") ? String(lower.dropFirst()) : lower
        if indexCandidate.count <= 3, let n = Int(indexCandidate), indexCandidate.allSatisfy(\.isNumber) {
            if n >= 1 && n <= boards.count {
                return .success(boards[n - 1])
            }
        }

        let cleanNeedle = lower.replacingOccurrences(of: "-", with: "")
        if cleanNeedle.count >= 4 {
            let prefixMatches = boards.filter {
                $0.id.uuidString.lowercased().replacingOccurrences(of: "-", with: "").hasPrefix(cleanNeedle)
            }
            if prefixMatches.count == 1 {
                return .success(prefixMatches[0])
            }
        }

        let available = boards.map(\.name).joined(separator: ", ")
        return .failure("Pinboard '\(ref)' not found. Available Pinboards: \(available)")
    }

    private func resolveOrCreatePinboard(
        _ rawRef: String,
        allowCreate: Bool,
        colorRaw: String?
    ) -> LookupResult<Pinboard> {
        switch resolvePinboard(rawRef) {
        case .success(let board):
            return .success(board)
        case .failure(let err):
            guard allowCreate else { return .failure(err) }
            switch resolveColorHex(colorRaw) {
            case .failure(let colorErr):
                return .failure(colorErr)
            case .success(let hex):
                let created = historyManager.createPinboard(name: rawRef, colorHex: hex)
                return .success(created)
            }
        }
    }

    private func resolveColorHex(_ raw: String?) -> LookupResult<String> {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .success(PinboardColor.blue.rawValue)
        }
        let lower = raw.lowercased()
        switch lower {
        case "red": return .success(PinboardColor.red.rawValue)
        case "orange": return .success(PinboardColor.orange.rawValue)
        case "yellow": return .success(PinboardColor.yellow.rawValue)
        case "green": return .success(PinboardColor.green.rawValue)
        case "mint": return .success(PinboardColor.mint.rawValue)
        case "blue": return .success(PinboardColor.blue.rawValue)
        case "indigo": return .success(PinboardColor.indigo.rawValue)
        case "purple": return .success(PinboardColor.purple.rawValue)
        case "pink": return .success(PinboardColor.pink.rawValue)
        case "gray", "grey": return .success(PinboardColor.gray.rawValue)
        default:
            if let parsed = ColorParser.parse(raw.hasPrefix("#") ? raw : "#\(raw)") ?? ColorParser.parse(raw) {
                return .success(parsed.hex)
            }
            return .failure("Invalid color '\(raw)'. Use red, orange, yellow, green, mint, blue, indigo, purple, pink, gray, or #RRGGBB")
        }
    }

    private func parseDateFilter(_ raw: String) -> HistoryDateFilter? {
        switch raw {
        case "today", "1d": return .today
        case "yesterday": return .yesterday
        case "week", "7d", "last7days", "last-week": return .last7Days
        case "month", "30d", "last30days", "last-month": return .last30Days
        default: return nil
        }
    }

    private func shortID(for id: UUID) -> String {
        String(id.uuidString.lowercased().prefix(8))
    }

    private func makeStatusDTO() -> PastoStatusDTO {
        let items = historyManager.items
        let pinnedCount = items.filter(\.isPinned).count
        let paused = clipboardMonitor?.isPaused ?? SettingsManager.shared.isPaused
        return PastoStatusDTO(
            backendMode: backendMode,
            appRunning: backendMode == "ipc",
            isPaused: paused,
            plainTextMode: SettingsManager.shared.plainTextMode,
            compactMode: SettingsManager.shared.compactMode,
            accessibilityTrusted: AccessibilityHelper.hasPermission,
            itemCount: items.count,
            pinnedCount: pinnedCount,
            pinboardCount: historyManager.pinboards.count,
            stackActive: pasteStackManager.isActive,
            stackCount: pasteStackManager.items.count,
            storePath: storePath,
            socketPath: socketPath,
            mcpHTTPEndpoint: PastoMCPHTTPStatusStore.shared.activeEndpoint
        )
    }

    private func makeStackDTO() -> PastoStackDTO {
        let dtos = pasteStackManager.items.enumerated().map { idx, item in
            makeItemDTO(item, index: idx + 1)
        }
        return PastoStackDTO(isActive: pasteStackManager.isActive, items: dtos)
    }

    private func makePinboardDTO(_ board: Pinboard, index: Int) -> PastoPinboardDTO {
        PastoPinboardDTO(
            index: index,
            id: board.id.uuidString.lowercased(),
            shortID: shortID(for: board.id),
            name: board.name,
            colorHex: board.colorHex,
            sortOrder: Int(board.sortOrder),
            itemCount: board.itemCount
        )
    }

    private func makeItemDTO(_ item: ClipboardItem, index: Int) -> PastoItemDTO {
        let colorDTO = item.parsedColor.map {
            PastoColorDTO(hex: $0.hex, rgb: $0.rgbString, hsl: $0.hslString)
        }
        let paths = item.fileURLs?.map(\.path)
        let singleLinePreview = (item.customTitle ?? item.displayText)
            .replacingOccurrences(of: "\r\n", with: " ↵ ")
            .replacingOccurrences(of: "\n", with: " ↵ ")
            .truncated(to: 96)

        return PastoItemDTO(
            index: index,
            id: item.id.uuidString.lowercased(),
            shortID: shortID(for: item.id),
            kind: item.cardKind.rawValue,
            contentType: item.contentType,
            createdAt: item.createdAt,
            customTitle: item.customTitle,
            preview: singleLinePreview,
            textContent: item.textContent,
            characterCount: item.characterCount,
            totalSizeBytes: item.totalSizeBytes,
            isPinned: item.isPinned,
            pinboards: item.sortedPinboards.map(\.name),
            sourceAppName: item.sourceAppName,
            sourceAppBundleID: item.sourceAppBundleID,
            detectedURL: item.detectedURL ?? item.urlValue?.absoluteString,
            linkTitle: item.linkTitle,
            color: colorDTO,
            imageWidth: item.imageWidth > 0 ? Int(item.imageWidth) : nil,
            imageHeight: item.imageHeight > 0 ? Int(item.imageHeight) : nil,
            ocrText: item.ocrText,
            filePaths: paths,
            formats: item.availableFormatBadges.map(\.label)
        )
    }

    private func triggerPasteKeystroke(targetApp: NSRunningApplication?) {
        if let targetApp {
            targetApp.activate(options: .activateIgnoringOtherApps)
        }

        let postEvent = {
            let cmdFlag = CGEventFlags(rawValue: UInt64(CGEventFlags.maskCommand.rawValue) | 0x000008)
            let source = CGEventSource(stateID: .combinedSessionState)
            source?.setLocalEventsFilterDuringSuppressionState(
                [.permitLocalMouseEvents, .permitSystemDefinedEvents],
                state: .eventSuppressionStateSuppressionInterval
            )
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: Constants.vKeyCode, keyDown: true)
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: Constants.vKeyCode, keyDown: false)
            keyDown?.flags = cmdFlag
            keyUp?.flags = cmdFlag
            keyDown?.post(tap: .cgSessionEventTap)
            keyUp?.post(tap: .cgSessionEventTap)
        }

        if backendMode == "ipc" {
            DispatchQueue.main.asyncAfter(deadline: .now() + Constants.pasteSimulationDelay) {
                postEvent()
            }
        } else {
            Thread.sleep(forTimeInterval: Constants.pasteSimulationDelay)
            postEvent()
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
}

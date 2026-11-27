import AppKit
import Combine
import os.log
import UniformTypeIdentifiers

class ClipboardMonitor: ObservableObject {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "PestoClipboard", category: "ClipboardMonitor")
    static var shared: ClipboardMonitor?

    /// Marker type used to identify clipboard content written by Pesto
    static let pestoPasteboardType = NSPasteboard.PasteboardType("com.pestoclipboard.source-marker")

    private let historyManager: ClipboardHistoryManaging
    private var lastChangeCount: Int = 0
    private var timer: Timer?
    private let pollInterval: TimeInterval = Constants.clipboardPollInterval
    private var skipNextCheck: Bool = false

    @Published var isPaused: Bool = SettingsManager.shared.isPaused {
        didSet {
            SettingsManager.shared.isPaused = isPaused

            if !isPaused {
                lastChangeCount = NSPasteboard.general.changeCount
                skipNextCheck = true
            }
        }
    }

    init(historyManager: ClipboardHistoryManaging) {
        self.historyManager = historyManager
        self.lastChangeCount = NSPasteboard.general.changeCount
        ClipboardMonitor.shared = self
    }

    func startMonitoring() {
        stopMonitoring()
        let scheduled = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.checkForChanges()
        }
        timer = scheduled
        RunLoop.current.add(scheduled, forMode: .common)
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    func togglePause() {
        isPaused.toggle()
    }

    private func checkForChanges() {
        guard !isPaused else { return }

        if skipNextCheck {
            skipNextCheck = false
            lastChangeCount = NSPasteboard.general.changeCount
            return
        }

        let pasteboard = NSPasteboard.general
        let currentChangeCount = pasteboard.changeCount

        guard currentChangeCount != lastChangeCount else { return }
        lastChangeCount = currentChangeCount

        extractAndStoreContent(from: pasteboard)
    }

    private func extractAndStoreContent(from pasteboard: NSPasteboard) {
        let settings = SettingsManager.shared

        if isFromPesto(pasteboard: pasteboard) {
            Self.logger.debug("Ignored clipboard content from Pesto (self-detection)")
            return
        }

        if settings.ignoreRemoteClipboard && isFromRemoteDevice(pasteboard: pasteboard) {
            Self.logger.debug("Ignored remote clipboard content (Universal Clipboard)")
            return
        }

        if settings.ignorePasswordManagers && isFromPasswordManager(pasteboard: pasteboard) {
            Self.logger.debug("Ignored password manager content")
            return
        }

        if let frontApp = NSWorkspace.shared.frontmostApplication,
           let bundlePath = frontApp.bundleURL?.path,
           settings.ignoredApps.contains(bundlePath) {
            Self.logger.debug("Ignored content from app: \(frontApp.localizedName ?? bundlePath, privacy: .public)")
            return
        }

        let sourceApp = SourceAppHelper.shared.captureFrontmostApp()

        // Check for files first (most specific)
        if settings.captureFiles, let fileURLs = extractFileURLs(from: pasteboard), !fileURLs.isEmpty {
            Self.logger.info("Captured \(fileURLs.count) file(s)")
            historyManager.addFileItem(urls: fileURLs, sourceApp: sourceApp)
            enqueueNewestItemIntoPasteStackIfNeeded()
            playCaptureSoundIfEnabled()
            return
        }

        // Check for images - extract ALL available formats + generate high-res card thumbnail
        if settings.captureImages {
            let imageContents = extractAllImageContents(from: pasteboard)
            if !imageContents.isEmpty {
                let thumbnailSourceData = imageContents.first { $0.type == NSPasteboard.PasteboardType.png.rawValue }?.data
                    ?? imageContents.first { $0.type == NSPasteboard.PasteboardType.tiff.rawValue }?.data
                    ?? imageContents.first?.data

                let thumbnailData: Data?
                if let sourceData = thumbnailSourceData {
                    thumbnailData = ThumbnailGenerator.generateThumbnail(
                        from: sourceData,
                        maxSize: Constants.cardThumbnailMaxSize
                    )
                    if thumbnailData == nil {
                        Self.logger.warning("Failed to generate thumbnail for image")
                    }
                } else {
                    thumbnailData = nil
                }

                let totalSize = imageContents.reduce(0) { $0 + $1.data.count }
                Self.logger.info("Captured image with \(imageContents.count) format(s), total \(totalSize) bytes")
                historyManager.addImageItem(contents: imageContents, thumbnailData: thumbnailData, sourceApp: sourceApp)
                enqueueNewestItemIntoPasteStackIfNeeded()
                playCaptureSoundIfEnabled()
                return
            }
        }

        // Check for text (including RTF & HTML)
        if settings.captureText {
            let (text, rtfData) = extractTextAndRTF(from: pasteboard)
            let htmlData = pasteboard.data(forType: .html)
            if let text = text, !text.isEmpty {
                Self.logger.info("Captured text (\(text.count) chars, RTF: \(rtfData != nil), HTML: \(htmlData != nil), plaintext mode: \(settings.plainTextMode))")
                if let manager = historyManager as? ClipboardHistoryManager {
                    manager.addTextItem(text, rtfData: rtfData, htmlData: htmlData, sourceApp: sourceApp)
                } else {
                    historyManager.addTextItem(text, rtfData: rtfData, sourceApp: sourceApp)
                }
                enqueueNewestItemIntoPasteStackIfNeeded()
                playCaptureSoundIfEnabled()

                if settings.plainTextMode, pasteboardHasFormatting(pasteboard) {
                    PasteHelper.writePlainText(text, to: pasteboard)
                    lastChangeCount = pasteboard.changeCount
                }
                return
            }
        }

        Self.logger.debug("Clipboard changed but no capturable content found. Types: \(pasteboard.types?.map(\.rawValue) ?? [], privacy: .public)")
    }

    private func enqueueNewestItemIntoPasteStackIfNeeded() {
        guard PasteStackManager.shared.isActive, let newest = historyManager.items.first else { return }
        PasteStackManager.shared.enqueue(newest)
    }

    private func playCaptureSoundIfEnabled() {
        guard SettingsManager.shared.soundEffectsEnabled else { return }
        NSSound(named: "Tink")?.play()
    }

    // MARK: - Remote Device Detection (Universal Clipboard)

    private func isFromRemoteDevice(pasteboard: NSPasteboard) -> Bool {
        let remoteClipboardType = NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")
        return pasteboard.types?.contains(remoteClipboardType) ?? false
    }

    // MARK: - Password Manager Detection

    private func isFromPasswordManager(pasteboard: NSPasteboard) -> Bool {
        let passwordManagerTypes = [
            "org.nspasteboard.ConcealedType",
            "org.nspasteboard.AutoGeneratedType",
            "com.agilebits.onepassword",
            "com.lastpass.LastPass",
            "com.bitwarden.desktop"
        ]

        let availableTypes = pasteboard.types ?? []
        for type in availableTypes {
            if passwordManagerTypes.contains(type.rawValue) {
                return true
            }
        }
        return false
    }

    // MARK: - Self-Detection (Ignore Pesto's own pastes)

    private func isFromPesto(pasteboard: NSPasteboard) -> Bool {
        pasteboard.types?.contains(Self.pestoPasteboardType) ?? false
    }

    private func pasteboardHasFormatting(_ pasteboard: NSPasteboard) -> Bool {
        let richTextTypes: [NSPasteboard.PasteboardType] = [.rtf, .rtfd, .html]
        return richTextTypes.contains { pasteboard.data(forType: $0) != nil }
    }

    // MARK: - Content Extraction

    struct PasteboardContent {
        let type: String
        let data: Data
    }

    private static let supportedImageTypes: Set<NSPasteboard.PasteboardType> = [
        .png,
        .tiff,
        .pdf,
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("com.adobe.pdf"),
        NSPasteboard.PasteboardType("com.adobe.illustrator.ai"),
        NSPasteboard.PasteboardType("com.seriflabs.persona.nodes"),
        NSPasteboard.PasteboardType("com.seriflabs.affinitydesigner"),
        NSPasteboard.PasteboardType("com.seriflabs.affinityphoto"),
        NSPasteboard.PasteboardType("com.seriflabs.affinitypublisher")
    ]

    private func extractAllImageContents(from pasteboard: NSPasteboard) -> [PasteboardContent] {
        var contents: [PasteboardContent] = []

        for item in pasteboard.pasteboardItems ?? [] {
            for type in item.types where Self.supportedImageTypes.contains(type) {
                if let data = item.data(forType: type) {
                    contents.append(PasteboardContent(type: type.rawValue, data: data))
                }
            }
        }

        if contents.isEmpty, let image = NSImage(pasteboard: pasteboard), let pngData = image.pngData() {
            contents.append(PasteboardContent(type: NSPasteboard.PasteboardType.png.rawValue, data: pngData))
        }

        return contents
    }

    private func extractFileURLs(from pasteboard: NSPasteboard) -> [URL]? {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL], !urls.isEmpty else {
            return nil
        }

        let existingURLs = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        return existingURLs.isEmpty ? nil : existingURLs
    }

    private func extractTextAndRTF(from pasteboard: NSPasteboard) -> (String?, Data?) {
        if let rtfData = pasteboard.data(forType: .rtf) {
            if let attributedString = NSAttributedString(rtf: rtfData, documentAttributes: nil) {
                return (attributedString.string, rtfData)
            }
        }

        if let text = pasteboard.string(forType: .string) {
            return (text, nil)
        }

        return (nil, nil)
    }
}

// MARK: - NSImage Extension

extension NSImage {
    func pngData() -> Data? {
        guard let tiffData = tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }
}

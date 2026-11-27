import AppKit
import ImageIO
import LinkPresentation
import QuickLookThumbnailing
import UniformTypeIdentifiers
import Vision

/// Asynchronous enrichment for copied Links (OpenGraph title & preview), Images (dimensions & OCR), and Files (QuickLook thumbnails).
final class MetadataEnrichmentService {
    static let shared = MetadataEnrichmentService()

    private init() {}

    // MARK: - Image Dimensions (Fast Header Read)

    nonisolated static func extractImageDimensions(from data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            return nil
        }
        return (width, height)
    }

    // MARK: - URL Detection

    nonisolated static func detectSingleURL(in text: String?) -> URL? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return nil
        }
        return url
    }

    // MARK: - Link Presentation Metadata Fetching

    func enrichLinkMetadata(for itemID: UUID, url: URL, historyManager: ClipboardHistoryManager) {
        let provider = LPMetadataProvider()
        provider.timeout = 8.0

        provider.startFetchingMetadata(for: url) { metadata, _ in
            guard let metadata else { return }
            let fetchedTitle = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)

            let imageProvider = metadata.imageProvider ?? metadata.iconProvider
            if let imageProvider {
                imageProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { rawData, _ in
                    let previewData = rawData.flatMap {
                        ThumbnailGenerator.generateThumbnail(from: $0, maxSize: Constants.cardThumbnailMaxSize)
                    }
                    Task { @MainActor in
                        historyManager.applyLinkMetadata(
                            toItemWithID: itemID,
                            title: fetchedTitle,
                            previewImageData: previewData
                        )
                    }
                }
            } else {
                Task { @MainActor in
                    historyManager.applyLinkMetadata(
                        toItemWithID: itemID,
                        title: fetchedTitle,
                        previewImageData: nil
                    )
                }
            }
        }
    }

    // MARK: - On-Device Vision OCR (Search Text Inside Screenshots)

    func enrichImageOCR(for itemID: UUID, imageData: Data, historyManager: ClipboardHistoryManager) {
        Task.detached(priority: .utility) {
            guard let recognized = Self.recognizeText(in: imageData), !recognized.isEmpty else {
                return
            }
            await MainActor.run {
                historyManager.applyOCRText(toItemWithID: itemID, ocrText: recognized)
            }
        }
    }

    nonisolated static func recognizeText(in imageData: Data, accurate: Bool = false) -> String? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accurate ? .accurate : .fast
        request.usesLanguageCorrection = accurate

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : String(joined.prefix(8000))
        } catch {
            return nil
        }
    }

    // MARK: - File QuickLook Thumbnail

    nonisolated static func generateFileThumbnailData(for url: URL, maxDimension: CGFloat = 240) async -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: maxDimension, height: maxDimension),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        do {
            let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard let cgImage = rep.cgImage.copy() else { return nil }
            let repBitmap = NSBitmapImageRep(cgImage: cgImage)
            return repBitmap.representation(using: .png, properties: [:])
        } catch {
            return nil
        }
    }
}

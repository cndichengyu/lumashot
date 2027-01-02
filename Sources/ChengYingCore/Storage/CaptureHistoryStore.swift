import AVFoundation
import Combine
import CoreGraphics
import Foundation

public final class CaptureHistoryStore: ObservableObject {
    @Published public private(set) var items: [CaptureItem] = []

    public let historyDirectory: URL
    public let thumbnailsDirectory: URL
    public let indexFileURL: URL

    public static var defaultHistoryDirectory: URL {
        SettingsStore.defaultStorageDirectory.appendingPathComponent("History", isDirectory: true)
    }

    public init(historyDirectory: URL? = nil) {
        let dir = historyDirectory ?? Self.defaultHistoryDirectory
        self.historyDirectory = dir
        self.thumbnailsDirectory = dir.appendingPathComponent("Thumbnails", isDirectory: true)
        self.indexFileURL = dir.appendingPathComponent("index.json")

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)

        load()
    }

    public func load() {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? JSONDecoder().decode([CaptureItem].self, from: data) else {
            items = []
            return
        }
        items = decoded.sorted(by: { $0.createdAt > $1.createdAt })
    }

    public func saveIndex() {
        do {
            try FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(items)
            try data.write(to: indexFileURL, options: .atomic)
        } catch {
            // Best-effort persistence
        }
    }

    /// Saves a screenshot into History storage, generates a thumbnail, and returns the created CaptureItem.
    @discardableResult
    public func addScreenshot(
        image: CGImage,
        title: String? = nil,
        format: ImageExportFormat = .png,
        quality: Double = 0.92,
        project: ChengYingProject? = nil,
        ocrText: String? = nil,
        tags: [String] = []
    ) throws -> CaptureItem {
        let id = UUID()
        let name = title ?? "澄影 \(Self.timestampString())"
        let fileURL = historyDirectory.appendingPathComponent("\(id.uuidString).\(format.fileExtension)")
        try ImageExporter.write(image: image, to: fileURL, format: format, quality: quality)

        var projectPath: String?
        if let project {
            let projURL = historyDirectory.appendingPathComponent("\(id.uuidString).\(ChengYingProject.fileExtension)")
            try ImageExporter.saveProject(project, to: projURL)
            projectPath = projURL.path
        }

        var thumbPath: String?
        if let thumb = ImageExporter.makeThumbnail(from: image, maxPixelDimension: 420) {
            let tURL = thumbnailsDirectory.appendingPathComponent("\(id.uuidString).png")
            try? ImageExporter.write(image: thumb, to: tURL, format: .png)
            thumbPath = tURL.path
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
        let item = CaptureItem(
            id: id,
            kind: .screenshot,
            title: name,
            filePath: fileURL.path,
            projectPath: projectPath,
            thumbnailPath: thumbPath,
            createdAt: Date(),
            pixelWidth: image.width,
            pixelHeight: image.height,
            fileSizeBytes: fileSize,
            ocrText: ocrText,
            tags: tags
        )

        items.insert(item, at: 0)
        saveIndex()
        return item
    }

    /// Registers an existing video or GIF capture in Capture History and creates a preview thumbnail.
    @discardableResult
    public func addMedia(
        kind: CaptureKind,
        sourceFileURL: URL,
        title: String? = nil,
        pixelWidth: Int,
        pixelHeight: Int,
        duration: TimeInterval? = nil,
        telemetryURL: URL? = nil,
        webcamURL: URL? = nil,
        tags: [String] = []
    ) throws -> CaptureItem {
        let id = UUID()
        let ext = sourceFileURL.pathExtension.isEmpty ? (kind == .gif ? "gif" : "mp4") : sourceFileURL.pathExtension
        let destURL = historyDirectory.appendingPathComponent("\(id.uuidString).\(ext)")
        if sourceFileURL.standardizedFileURL != destURL.standardizedFileURL {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: sourceFileURL, to: destURL)
        }

        var storedTelemetryPath: String?
        if let telemetryURL, FileManager.default.fileExists(atPath: telemetryURL.path) {
            let destTel = historyDirectory.appendingPathComponent("\(id.uuidString).telemetry.json")
            try? FileManager.default.copyItem(at: telemetryURL, to: destTel)
            storedTelemetryPath = destTel.path
        }

        var storedWebcamPath: String?
        if let webcamURL, FileManager.default.fileExists(atPath: webcamURL.path) {
            let destCam = historyDirectory.appendingPathComponent("\(id.uuidString).webcam.mov")
            try? FileManager.default.copyItem(at: webcamURL, to: destCam)
            storedWebcamPath = destCam.path
        }

        var thumbPath: String?
        if kind == .gif, let cg = ImageExporter.loadCGImage(from: destURL),
           let thumb = ImageExporter.makeThumbnail(from: cg, maxPixelDimension: 420) {
            let tURL = thumbnailsDirectory.appendingPathComponent("\(id.uuidString).png")
            try? ImageExporter.write(image: thumb, to: tURL, format: .png)
            thumbPath = tURL.path
        } else if kind == .video {
            let asset = AVURLAsset(url: destURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 420, height: 420)
            if let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.1, preferredTimescale: 600), actualTime: nil) {
                let tURL = thumbnailsDirectory.appendingPathComponent("\(id.uuidString).png")
                try? ImageExporter.write(image: cg, to: tURL, format: .png)
                thumbPath = tURL.path
            }
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
        let item = CaptureItem(
            id: id,
            kind: kind,
            title: title ?? "澄影 \(Self.timestampString())",
            filePath: destURL.path,
            thumbnailPath: thumbPath,
            telemetryPath: storedTelemetryPath,
            webcamPath: storedWebcamPath,
            createdAt: Date(),
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            duration: duration,
            fileSizeBytes: fileSize,
            tags: tags
        )

        items.insert(item, at: 0)
        saveIndex()
        return item
    }

    public func updateItem(_ item: CaptureItem) {
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx] = item
            saveIndex()
        }
    }

    public func updateOCRText(for itemID: UUID, text: String) {
        if let idx = items.firstIndex(where: { $0.id == itemID }) {
            items[idx].ocrText = text
            saveIndex()
        }
    }

    public func updateCloudShare(for itemID: UUID, url: String, shareID: String) {
        if let idx = items.firstIndex(where: { $0.id == itemID }) {
            items[idx].cloudURL = url
            items[idx].cloudShareID = shareID
            saveIndex()
        }
    }

    public func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        removeFiles(for: removed)
        saveIndex()
    }

    public func clearAll() {
        for item in items {
            removeFiles(for: item)
        }
        items.removeAll()
        saveIndex()
    }

    /// Filters Capture History by type (`All` / `Screenshots` / `Videos` / `GIFs`) and full-text query (title, tags, OCR text).
    public func filtered(by filter: HistoryFilter, searchQuery: String = "") -> [CaptureItem] {
        let byKind = items.filter { item in
            switch filter {
            case .all: return true
            case .screenshots: return item.kind == .screenshot
            case .videos: return item.kind == .video
            case .gifs: return item.kind == .gif
            }
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return byKind }

        return byKind.filter { item in
            if item.title.lowercased().contains(trimmed) { return true }
            if let ocr = item.ocrText?.lowercased(), ocr.contains(trimmed) { return true }
            if item.tags.contains(where: { $0.lowercased().contains(trimmed) }) { return true }
            return false
        }
    }

    /// Removes entries older than `retention` relative to `now` (default 1 month).
    @discardableResult
    public func pruneExpired(retention: HistoryRetention, now: Date = Date()) -> Int {
        guard let maxAge = retention.maxAgeSeconds else { return 0 }
        let cutoff = now.addingTimeInterval(-maxAge)
        let expired = items.filter { $0.createdAt < cutoff }
        guard !expired.isEmpty else { return 0 }

        for item in expired {
            removeFiles(for: item)
        }
        items.removeAll(where: { $0.createdAt < cutoff })
        saveIndex()
        return expired.count
    }

    public var totalStorageBytes: Int64 {
        items.reduce(0) { $0 + $1.fileSizeBytes }
    }

    private func removeFiles(for item: CaptureItem) {
        let paths = [item.filePath, item.projectPath, item.thumbnailPath, item.telemetryPath, item.webcamPath].compactMap { $0 }
        for path in paths {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private static func timestampString() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return df.string(from: Date())
    }
}

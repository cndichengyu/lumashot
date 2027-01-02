import CoreGraphics
import Foundation

public enum CaptureMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case area
    case fullscreen
    case window
    case scrolling
    case selfTimer
    case ocr
    case record

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .area: return "区域"
        case .fullscreen: return "全屏"
        case .window: return "窗口"
        case .scrolling: return "长截图"
        case .selfTimer: return "倒计时"
        case .ocr: return "文字识别"
        case .record: return "录屏"
        }
    }

    public var symbolName: String {
        switch self {
        case .area: return "dashed"
        case .fullscreen: return "macwindow.on.rectangle"
        case .window: return "macwindow"
        case .scrolling: return "arrow.up.and.down.text.horizontal"
        case .selfTimer: return "timer"
        case .ocr: return "text.viewfinder"
        case .record: return "record.circle"
        }
    }
}

public enum CaptureKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case screenshot
    case video
    case gif

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .screenshot: return "截图"
        case .video: return "视频"
        case .gif: return "GIF"
        }
    }
}

public enum HistoryFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case all
    case screenshots
    case videos
    case gifs

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .screenshots: return "截图"
        case .videos: return "视频"
        case .gifs: return "GIF"
        }
    }
}

public enum AspectRatioPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case free
    case ratio16x9
    case ratio16x10
    case ratio4x3
    case ratio1x1
    case ratio4x5
    case ratio9x16
    case ratio2x1

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .free: return "自由"
        case .ratio16x9: return "16:9"
        case .ratio16x10: return "16:10"
        case .ratio4x3: return "4:3"
        case .ratio1x1: return "1:1"
        case .ratio4x5: return "4:5"
        case .ratio9x16: return "9:16"
        case .ratio2x1: return "2:1"
        }
    }

    public var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .ratio16x9: return 16.0 / 9.0
        case .ratio16x10: return 16.0 / 10.0
        case .ratio4x3: return 4.0 / 3.0
        case .ratio1x1: return 1.0
        case .ratio4x5: return 4.0 / 5.0
        case .ratio9x16: return 9.0 / 16.0
        case .ratio2x1: return 2.0
        }
    }
}

public enum WindowCaptureStyle: String, Codable, CaseIterable, Sendable {
    case transparent
    case withBackground
}

public struct LastSelectionRecord: Codable, Equatable, Sendable {
    /// Stored in AppKit global coordinates.
    public var appKitRect: CGRect
    public var displayID: UInt32
    public var updatedAt: Date

    public init(appKitRect: CGRect, displayID: UInt32, updatedAt: Date = Date()) {
        self.appKitRect = appKitRect
        self.displayID = displayID
        self.updatedAt = updatedAt
    }
}

public struct CaptureItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: CaptureKind
    public var title: String
    public var filePath: String
    public var projectPath: String?
    public var thumbnailPath: String?
    public var telemetryPath: String?
    public var webcamPath: String?
    public var createdAt: Date
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var duration: TimeInterval?
    public var fileSizeBytes: Int64
    public var ocrText: String?
    public var tags: [String]
    public var cloudURL: String?
    public var cloudShareID: String?

    public init(
        id: UUID = UUID(),
        kind: CaptureKind,
        title: String,
        filePath: String,
        projectPath: String? = nil,
        thumbnailPath: String? = nil,
        telemetryPath: String? = nil,
        webcamPath: String? = nil,
        createdAt: Date = Date(),
        pixelWidth: Int,
        pixelHeight: Int,
        duration: TimeInterval? = nil,
        fileSizeBytes: Int64 = 0,
        ocrText: String? = nil,
        tags: [String] = [],
        cloudURL: String? = nil,
        cloudShareID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.filePath = filePath
        self.projectPath = projectPath
        self.thumbnailPath = thumbnailPath
        self.telemetryPath = telemetryPath
        self.webcamPath = webcamPath
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
        self.fileSizeBytes = fileSizeBytes
        self.ocrText = ocrText
        self.tags = tags
        self.cloudURL = cloudURL
        self.cloudShareID = cloudShareID
    }

    public var fileURL: URL { URL(fileURLWithPath: filePath) }
    public var projectURL: URL? { projectPath.map { URL(fileURLWithPath: $0) } }
    public var thumbnailURL: URL? { thumbnailPath.map { URL(fileURLWithPath: $0) } }
    public var telemetryURL: URL? { telemetryPath.map { URL(fileURLWithPath: $0) } }
    public var webcamURL: URL? { webcamPath.map { URL(fileURLWithPath: $0) } }

    public var dimensionsLabel: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public var formattedDuration: String? {
        guard let duration else { return nil }
        let total = max(0, Int(round(duration)))
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

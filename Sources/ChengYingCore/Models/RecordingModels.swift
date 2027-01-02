import CoreGraphics
import Foundation

public enum RecordingFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case mp4
    case gif

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .mp4: return "MP4 视频 (H.264)"
        case .gif: return "动态 GIF"
        }
    }
}

public enum RecordingQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard
    case high
    case ultra

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "标准"
        case .high: return "高清"
        case .ultra: return "超清 (4K)"
        }
    }

    public var bitRate: Int {
        switch self {
        case .standard: return 6_000_000
        case .high: return 14_000_000
        case .ultra: return 28_000_000
        }
    }
}

public enum WebcamShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case circle
    case roundedSquare

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .circle: return "圆形"
        case .roundedSquare: return "圆角方形"
        }
    }
}

public enum WebcamPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case bottomLeft
    case bottomRight
    case topLeft
    case topRight
    case fullscreen

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        case .topLeft: return "左上角"
        case .topRight: return "右上角"
        case .fullscreen: return "全屏"
        }
    }
}

public enum ClickHighlightStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case outline
    case filled

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .outline: return "描边圆环"
        case .filled: return "实心圆点"
        }
    }
}

public enum KeystrokeStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case dark
    case light

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .dark: return "深色"
        case .light: return "浅色"
        }
    }
}

public enum KeystrokePosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case bottomCenter
    case bottomLeft
    case bottomRight
    case topCenter

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .bottomCenter: return "底部居中"
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        case .topCenter: return "顶部居中"
        }
    }
}

public struct CursorSample: Codable, Equatable, Sendable {
    public var timestamp: TimeInterval
    /// Normalized position in capture rect: x in [0, 1], y in [0, 1] (top-left origin).
    public var normalizedX: Double
    public var normalizedY: Double
    public var isPressed: Bool

    public init(timestamp: TimeInterval, normalizedX: Double, normalizedY: Double, isPressed: Bool = false) {
        self.timestamp = timestamp
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
        self.isPressed = isPressed
    }
}

public struct ClickTelemetryEvent: Codable, Equatable, Sendable {
    public var timestamp: TimeInterval
    public var normalizedX: Double
    public var normalizedY: Double
    public var isRightClick: Bool

    public init(timestamp: TimeInterval, normalizedX: Double, normalizedY: Double, isRightClick: Bool = false) {
        self.timestamp = timestamp
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
        self.isRightClick = isRightClick
    }
}

public struct KeystrokeTelemetryEvent: Codable, Equatable, Sendable {
    public var timestamp: TimeInterval
    public var displayText: String
    public var isCommandShortcut: Bool

    public init(timestamp: TimeInterval, displayText: String, isCommandShortcut: Bool) {
        self.timestamp = timestamp
        self.displayText = displayText
        self.isCommandShortcut = isCommandShortcut
    }
}

public struct RecordingTelemetry: Codable, Equatable, Sendable {
    public var captureWidth: Int
    public var captureHeight: Int
    public var duration: TimeInterval
    public var cursorSamples: [CursorSample]
    public var clickEvents: [ClickTelemetryEvent]
    public var keystrokeEvents: [KeystrokeTelemetryEvent]

    public init(
        captureWidth: Int,
        captureHeight: Int,
        duration: TimeInterval,
        cursorSamples: [CursorSample] = [],
        clickEvents: [ClickTelemetryEvent] = [],
        keystrokeEvents: [KeystrokeTelemetryEvent] = []
    ) {
        self.captureWidth = captureWidth
        self.captureHeight = captureHeight
        self.duration = duration
        self.cursorSamples = cursorSamples
        self.clickEvents = clickEvents
        self.keystrokeEvents = keystrokeEvents
    }
}

public enum StudioCursorStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case pointer
    case hand
    case circle

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .pointer: return "指针"
        case .hand: return "手型"
        case .circle: return "圆点"
        }
    }
}

public enum StudioCursorMotion: String, Codable, CaseIterable, Identifiable, Sendable {
    case natural
    case smooth

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .natural: return "自然"
        case .smooth: return "平滑"
        }
    }
}

public struct CursorAppearance: Codable, Equatable, Sendable {
    public var showCursor: Bool
    public var scale: Double
    public var style: StudioCursorStyle
    public var motion: StudioCursorMotion
    public var pressEffect: Bool
    public var rippleAnimation: Bool
    public var clickColor: CodableColor

    public init(
        showCursor: Bool = true,
        scale: Double = 1.6,
        style: StudioCursorStyle = .pointer,
        motion: StudioCursorMotion = .smooth,
        pressEffect: Bool = true,
        rippleAnimation: Bool = true,
        clickColor: CodableColor = .accentBlue
    ) {
        self.showCursor = showCursor
        self.scale = scale
        self.style = style
        self.motion = motion
        self.pressEffect = pressEffect
        self.rippleAnimation = rippleAnimation
        self.clickColor = clickColor
    }
}

public struct ZoomSegment: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var scale: Double
    public var followCursor: Bool
    public var fixedFocusX: Double
    public var fixedFocusY: Double

    public init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        scale: Double = 1.8,
        followCursor: Bool = true,
        fixedFocusX: Double = 0.5,
        fixedFocusY: Double = 0.5
    ) {
        self.id = id
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime + 0.2, endTime)
        self.scale = min(max(scale, 1.1), 4.0)
        self.followCursor = followCursor
        self.fixedFocusX = min(max(fixedFocusX, 0), 1)
        self.fixedFocusY = min(max(fixedFocusY, 0), 1)
    }

    public var label: String {
        "缩放 \(Int(round(scale * 100)))%"
    }
}

public struct CutSegment: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var startTime: TimeInterval
    public var endTime: TimeInterval

    public init(id: UUID = UUID(), startTime: TimeInterval, endTime: TimeInterval) {
        self.id = id
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime + 0.1, endTime)
    }

    public var duration: TimeInterval { max(0, endTime - startTime) }
}

public struct WebcamOverlayConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var position: WebcamPosition
    public var sizeFraction: Double
    public var shape: WebcamShape
    public var mirrored: Bool

    public init(
        enabled: Bool = false,
        position: WebcamPosition = .bottomRight,
        sizeFraction: Double = 0.20,
        shape: WebcamShape = .circle,
        mirrored: Bool = true
    ) {
        self.enabled = enabled
        self.position = position
        self.sizeFraction = sizeFraction
        self.shape = shape
        self.mirrored = mirrored
    }
}

public struct StudioProject: Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var videoPath: String
    public var webcamPath: String?
    public var telemetry: RecordingTelemetry
    public var trimStart: TimeInterval
    public var trimEnd: TimeInterval
    public var cutSegments: [CutSegment]
    public var zoomSegments: [ZoomSegment]
    public var cursorAppearance: CursorAppearance
    public var background: BackgroundConfiguration
    public var systemAudioVolume: Double
    public var micVolume: Double
    public var motionBlurEnabled: Bool
    public var motionBlurIntensity: Double
    public var webcamOverlay: WebcamOverlayConfig
    public var outputAspectRatio: AspectRatioPreset

    public init(
        id: UUID = UUID(),
        title: String = "录屏项目",
        videoPath: String,
        webcamPath: String? = nil,
        telemetry: RecordingTelemetry,
        trimStart: TimeInterval = 0,
        trimEnd: TimeInterval? = nil,
        cutSegments: [CutSegment] = [],
        zoomSegments: [ZoomSegment] = [],
        cursorAppearance: CursorAppearance = CursorAppearance(),
        background: BackgroundConfiguration = BackgroundConfiguration(
            enabled: true,
            kind: .gradient,
            gradientID: "g05",
            padding: 72,
            inset: 0,
            autoBalance: false,
            shadowIntensity: 0.6,
            cornerRadius: 16
        ),
        systemAudioVolume: Double = 1.0,
        micVolume: Double = 1.0,
        motionBlurEnabled: Bool = true,
        motionBlurIntensity: Double = 0.35,
        webcamOverlay: WebcamOverlayConfig = WebcamOverlayConfig(),
        outputAspectRatio: AspectRatioPreset = .free
    ) {
        self.id = id
        self.title = title
        self.videoPath = videoPath
        self.webcamPath = webcamPath
        self.telemetry = telemetry
        self.trimStart = max(0, trimStart)
        self.trimEnd = trimEnd ?? telemetry.duration
        self.cutSegments = cutSegments
        self.zoomSegments = zoomSegments
        self.cursorAppearance = cursorAppearance
        self.background = background
        self.systemAudioVolume = systemAudioVolume
        self.micVolume = micVolume
        self.motionBlurEnabled = motionBlurEnabled
        self.motionBlurIntensity = motionBlurIntensity
        self.webcamOverlay = webcamOverlay
        self.outputAspectRatio = outputAspectRatio
    }

    public var videoURL: URL { URL(fileURLWithPath: videoPath) }
    public var webcamURL: URL? { webcamPath.map { URL(fileURLWithPath: $0) } }

    /// Total exported duration after applying trim and cut segments.
    public var effectiveDuration: TimeInterval {
        let base = max(0, trimEnd - trimStart)
        let cutTotal = cutSegments.reduce(0.0) { partial, cut in
            let s = max(cut.startTime, trimStart)
            let e = min(cut.endTime, trimEnd)
            return partial + max(0, e - s)
        }
        return max(0.1, base - cutTotal)
    }
}

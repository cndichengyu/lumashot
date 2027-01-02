import Foundation

public enum ShortcutAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case allInOne
    case captureArea
    case capturePreviousArea
    case captureFullscreen
    case captureWindow
    case scrollingCapture
    case captureTextOCR
    case selfTimer
    case recordScreen
    case pinFromClipboard
    case openHistory
    case toggleDesktopIcons
    case restoreRecentlyClosed
    case toggleHideOverlays
    case unlockAllPinned

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .allInOne: return "全能模式"
        case .captureArea: return "区域截图"
        case .capturePreviousArea: return "上次区域截图"
        case .captureFullscreen: return "全屏截图"
        case .captureWindow: return "窗口截图"
        case .scrollingCapture: return "滚动长截图"
        case .captureTextOCR: return "识别文字 (OCR)"
        case .selfTimer: return "定时截图"
        case .recordScreen: return "录制屏幕"
        case .pinFromClipboard: return "贴图剪贴板"
        case .openHistory: return "捕获历史"
        case .toggleDesktopIcons: return "隐藏 / 显示桌面图标"
        case .restoreRecentlyClosed: return "恢复最近关闭的浮层"
        case .toggleHideOverlays: return "临时隐藏浮层"
        case .unlockAllPinned: return "解锁所有置顶贴图"
        }
    }
}

public struct ShortcutBinding: Codable, Equatable, Hashable, Sendable {
    /// Carbon virtual keyCode (e.g. kVK_ANSI_4 = 21).
    public var keyCode: UInt32
    /// Bitmask: 1 = Cmd, 2 = Shift, 4 = Option, 8 = Control.
    public var modifiers: UInt32
    public var keyDisplay: String

    public init(keyCode: UInt32, modifiers: UInt32, keyDisplay: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyDisplay = keyDisplay
    }

    public static let cmdFlag: UInt32 = 1
    public static let shiftFlag: UInt32 = 2
    public static let optionFlag: UInt32 = 4
    public static let controlFlag: UInt32 = 8

    public var formattedShortcut: String {
        var result = ""
        if (modifiers & Self.controlFlag) != 0 { result += "⌃" }
        if (modifiers & Self.optionFlag) != 0 { result += "⌥" }
        if (modifiers & Self.shiftFlag) != 0 { result += "⇧" }
        if (modifiers & Self.cmdFlag) != 0 { result += "⌘" }
        result += keyDisplay
        return result
    }

    public static let defaultBindings: [ShortcutAction: ShortcutBinding] = [
        .allInOne: ShortcutBinding(keyCode: 23, modifiers: cmdFlag | shiftFlag, keyDisplay: "5"),       // ⇧⌘5
        .captureArea: ShortcutBinding(keyCode: 21, modifiers: cmdFlag | shiftFlag, keyDisplay: "4"),    // ⇧⌘4
        .capturePreviousArea: ShortcutBinding(keyCode: 35, modifiers: cmdFlag | shiftFlag, keyDisplay: "P"), // ⇧⌘P
        .captureFullscreen: ShortcutBinding(keyCode: 20, modifiers: cmdFlag | shiftFlag, keyDisplay: "3"), // ⇧⌘3
        .captureWindow: ShortcutBinding(keyCode: 13, modifiers: cmdFlag | shiftFlag, keyDisplay: "W"),  // ⇧⌘W
        .scrollingCapture: ShortcutBinding(keyCode: 1, modifiers: cmdFlag | shiftFlag, keyDisplay: "S"),// ⇧⌘S
        .captureTextOCR: ShortcutBinding(keyCode: 19, modifiers: cmdFlag | shiftFlag, keyDisplay: "2"), // ⇧⌘2
        .selfTimer: ShortcutBinding(keyCode: 17, modifiers: cmdFlag | shiftFlag, keyDisplay: "T"),      // ⇧⌘T
        .recordScreen: ShortcutBinding(keyCode: 22, modifiers: cmdFlag | shiftFlag, keyDisplay: "6"),   // ⇧⌘6
        .pinFromClipboard: ShortcutBinding(keyCode: 35, modifiers: cmdFlag | optionFlag, keyDisplay: "P"), // ⌥⌘P
        .openHistory: ShortcutBinding(keyCode: 4, modifiers: cmdFlag | shiftFlag, keyDisplay: "H"),     // ⇧⌘H
        .toggleDesktopIcons: ShortcutBinding(keyCode: 2, modifiers: cmdFlag | optionFlag, keyDisplay: "D"), // ⌥⌘D
        .restoreRecentlyClosed: ShortcutBinding(keyCode: 15, modifiers: cmdFlag | shiftFlag, keyDisplay: "R"), // ⇧⌘R
        .toggleHideOverlays: ShortcutBinding(keyCode: 31, modifiers: cmdFlag | optionFlag, keyDisplay: "O"), // ⌥⌘O
        .unlockAllPinned: ShortcutBinding(keyCode: 37, modifiers: cmdFlag | optionFlag | controlFlag, keyDisplay: "L") // ⌃⌥⌘L
    ]
}

public enum ImageExportFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case png
    case jpeg
    case tiff
    case heic

    public var id: String { rawValue }
    public var displayName: String { rawValue.uppercased() }
    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        case .heic: return "heic"
        }
    }
}

public enum OverlayCorner: String, Codable, CaseIterable, Identifiable, Sendable {
    case bottomLeft
    case bottomRight
    case topLeft
    case topRight

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        case .topLeft: return "左上角"
        case .topRight: return "右上角"
        }
    }
}

public enum OverlaySize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small
    case medium
    case large

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }

    public var cardWidth: CGFloat {
        switch self {
        case .small: return 220
        case .medium: return 270
        case .large: return 330
        }
    }
}

public enum HistoryRetention: String, Codable, CaseIterable, Identifiable, Sendable {
    case sevenDays
    case fourteenDays
    case oneMonth
    case forever

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .sevenDays: return "7 天"
        case .fourteenDays: return "14 天"
        case .oneMonth: return "1 个月"
        case .forever: return "永久保留"
        }
    }

    public var maxAgeSeconds: TimeInterval? {
        switch self {
        case .sevenDays: return 7 * 86_400
        case .fourteenDays: return 14 * 86_400
        case .oneMonth: return 30 * 86_400
        case .forever: return nil
        }
    }
}

public enum DesktopIconHideMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case instantOverlay
    case finderRestart

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .instantOverlay: return "无闪烁壁纸遮罩（推荐）"
        case .finderRestart: return "原生访达切换（重启 Finder）"
        }
    }
}

public enum CloudProviderMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case localShareServer
    case customEndpoint
    case syncedFolder

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .localShareServer: return "内置本地即时分享服务"
        case .customEndpoint: return "自定义 HTTP 上传接口"
        case .syncedFolder: return "同步文件夹（iCloud / Dropbox）"
        }
    }
}

public enum CloudExpiryOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case never
    case afterOneView
    case tenMinutes
    case oneHour
    case oneDay
    case sevenDays

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .never: return "永不过期"
        case .afterOneView: return "阅后即焚（查看 1 次后销毁）"
        case .tenMinutes: return "10 分钟"
        case .oneHour: return "1 小时"
        case .oneDay: return "24 小时"
        case .sevenDays: return "7 天"
        }
    }

    public var durationSeconds: TimeInterval? {
        switch self {
        case .never, .afterOneView: return nil
        case .tenMinutes: return 600
        case .oneHour: return 3600
        case .oneDay: return 86400
        case .sevenDays: return 7 * 86400
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    // Tab 1: General
    public var launchAtLogin: Bool = false
    public var showInDock: Bool = false
    public var playSounds: Bool = true
    public var exportDirectoryPath: String = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop")
    public var filenameTemplate: String = "澄影 {date} {time}"
    public var imageFormat: ImageExportFormat = .png
    public var jpegQuality: Double = 0.90
    public var retinaScale2x: Bool = true
    public var showQuickAccessAfterCapture: Bool = true
    public var autoCopyAfterCapture: Bool = true
    public var autoSaveAfterCapture: Bool = false

    // Tab 2: Shortcuts
    public var shortcuts: [ShortcutAction: ShortcutBinding] = ShortcutBinding.defaultBindings

    // Tab 3: Floating Preview Overlay
    public var overlayCorner: OverlayCorner = .bottomLeft
    public var overlaySize: OverlaySize = .medium
    public var overlayAutoCloseSeconds: Int = 0 // 0 = never
    public var overlayShowFileInfo: Bool = true
    public var overlaySwipeToDismiss: Bool = true
    public var overlayOnCursorDisplay: Bool = true

    // Tab 4: Wallpaper
    public var windowCaptureStyle: WindowCaptureStyle = .transparent
    public var windowCaptureIncludeShadow: Bool = true
    public var windowCapturePadding: CGFloat = 48
    public var defaultBackground: BackgroundConfiguration = BackgroundConfiguration()
    public var backgroundPresets: [BackgroundPreset] = BackgroundCatalog.defaultPresets

    // Tab 5: Screenshots
    public var showCrosshair: Bool = true
    public var showMagnifier: Bool = true
    public var freezeScreen: Bool = true
    public var showCursorInScreenshots: Bool = false
    public var selfTimerSeconds: Int = 5
    public var autoHideDesktopIconsForScreenshots: Bool = false
    public var ocrPreserveLineBreaks: Bool = true
    public var ocrAutoIndexHistoryInBackground: Bool = false
    public var ocrLanguages: [String] = ["en-US", "zh-Hans", "zh-Hant", "ja-JP", "ko-KR", "de-DE", "fr-FR", "es-ES"]
    public var lastSelection: LastSelectionRecord? = nil

    // Tab 6: Screen Recording
    public var recordingFormat: RecordingFormat = .mp4
    public var recordingFPS: Int = 60
    public var gifFPS: Int = 15
    public var gifMaxWidth: Int = 1280
    public var recordingQuality: RecordingQuality = .high
    public var recordSystemAudio: Bool = true
    public var recordMicrophone: Bool = false
    public var microphoneDeviceID: String? = nil
    public var recordCamera: Bool = false
    public var cameraDeviceID: String? = nil
    public var webcamShape: WebcamShape = .circle
    public var webcamPosition: WebcamPosition = .bottomRight
    public var showCursorInRecording: Bool = true
    public var highlightClicks: Bool = true
    public var clickHighlightColor: CodableColor = .accentBlue
    public var clickHighlightSize: CGFloat = 34
    public var clickHighlightStyle: ClickHighlightStyle = .outline
    public var clickHighlightAnimated: Bool = true
    public var showKeystrokes: Bool = false
    public var keystrokePosition: KeystrokePosition = .bottomCenter
    public var keystrokeStyle: KeystrokeStyle = .dark
    public var keystrokeScale: Double = 1.0
    public var keystrokeOnlyCommandKeys: Bool = false
    public var autoHideDesktopIconsForRecording: Bool = true
    public var enableDoNotDisturbDuringRecording: Bool = true
    public var autoOpenStudioAfterRecording: Bool = true

    // Tab 7: Annotate
    public var defaultAnnotationColor: CodableColor = .red
    public var defaultStrokeWidth: CGFloat = 4.0
    public var defaultArrowStyle: ArrowStyle = .standard
    public var defaultTextStyle: TextAnnotationStyle = .filledPill
    public var defaultFontSize: CGFloat = 30.0
    public var smoothPencilStrokes: Bool = true
    public var smartHighlighterTextDetection: Bool = true
    public var randomizePixelate: Bool = true
    public var defaultBlurMode: BlurMode = .smooth
    public var autoSaveChengYingProjects: Bool = true
    public var favoriteColors: [CodableColor] = CodableColor.defaultAnnotationPalette

    // Tab 8: Cloud
    public var cloudProvider: CloudProviderMode = .localShareServer
    public var cloudServerPort: UInt16 = 48123
    public var cloudCustomEndpointURL: String = ""
    public var cloudCustomAuthHeader: String = ""
    public var cloudSyncedFolderPath: String = (NSHomeDirectory() as NSString).appendingPathComponent("Pictures/澄影分享")
    public var cloudDefaultPassword: String = ""
    public var cloudDefaultExpiry: CloudExpiryOption = .never
    public var cloudCopyLinkAfterUpload: Bool = true

    // Tab 9: Advanced
    public var historyRetention: HistoryRetention = .oneMonth
    public var desktopIconHideMethod: DesktopIconHideMethod = .instantOverlay

    public init() {}

    public func formattedFilename(prefix: String? = nil, date: Date = Date(), ext: String) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH.mm.ss"

        let template = prefix ?? filenameTemplate
        let base = template
            .replacingOccurrences(of: "{date}", with: dateFormatter.string(from: date))
            .replacingOccurrences(of: "{time}", with: timeFormatter.string(from: date))
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: ".")
        return "\(base).\(ext)"
    }
}

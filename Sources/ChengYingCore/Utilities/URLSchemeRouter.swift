import Foundation

/// Actions supported by the `chengying://` URL scheme API for local workflow automation.
public enum ChengYingURLAction: Equatable, Sendable {
    case allInOne
    case captureArea(action: String?)
    case capturePreviousArea(action: String?)
    case captureFullscreen(action: String?)
    case captureWindow(action: String?)
    case scrollingCapture(action: String?)
    case captureText
    case selfTimer(seconds: Int?)
    case recordScreen
    case openAnnotate(filepath: String?)
    case openVideoEditor(filepath: String?)
    case openHistory
    case pin(filepath: String?)
    case toggleDesktopIcons
    case hideDesktopIcons
    case showDesktopIcons
    case restoreRecentlyClosed
    case openSettings(tab: String?)
}

public enum URLSchemeRouter {
    public static let scheme = "chengying"

    public static func parse(url: URL) -> ChengYingURLAction? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let host = (url.host ?? "").lowercased()
        let pathComponent = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let command = host.isEmpty ? pathComponent : host

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var params: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            if let value = item.value {
                params[item.name.lowercased()] = value
            }
        }

        switch command {
        case "capture-menu":
            return .allInOne
        case "capture-area":
            return .captureArea(action: params["action"])
        case "capture-previous-area":
            return .capturePreviousArea(action: params["action"])
        case "capture-fullscreen":
            return .captureFullscreen(action: params["action"])
        case "capture-window":
            return .captureWindow(action: params["action"])
        case "capture-scroll":
            return .scrollingCapture(action: params["action"])
        case "capture-text", "ocr":
            return .captureText
        case "self-timer":
            let seconds = params["seconds"].flatMap { Int($0) }
            return .selfTimer(seconds: seconds)
        case "record-screen":
            return .recordScreen
        case "open-editor", "editor":
            return .openAnnotate(filepath: params["filepath"])
        case "open-video-editor", "video":
            return .openVideoEditor(filepath: params["filepath"])
        case "open-history", "history":
            return .openHistory
        case "pin":
            return .pin(filepath: params["filepath"])
        case "toggle-desktop-icons":
            return .toggleDesktopIcons
        case "hide-desktop-icons":
            return .hideDesktopIcons
        case "show-desktop-icons":
            return .showDesktopIcons
        case "restore-recently-closed":
            return .restoreRecentlyClosed
        case "open-settings", "settings":
            return .openSettings(tab: params["tab"])
        default:
            return nil
        }
    }

    public static func makeURL(for command: String, query: [String: String] = [:]) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = command
        if !query.isEmpty {
            components.queryItems = query.sorted(by: { $0.key < $1.key }).map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
        }
        return components.url
    }

    public static let documentedEndpoints: [(title: String, url: String, description: String)] = [
        ("全能模式", "chengying://capture-menu", "呼出全能捕获悬浮工具条"),
        ("区域截图", "chengying://capture-area", "进入区域框选截图"),
        ("上次区域截图", "chengying://capture-previous-area", "按上次选区立即复拍"),
        ("全屏截图", "chengying://capture-fullscreen", "截取整个当前屏幕"),
        ("窗口截图", "chengying://capture-window", "点选并截取指定窗口"),
        ("滚动长截图", "chengying://capture-scroll", "开启纵向/横向滚动长截图"),
        ("识别文字 (OCR)", "chengying://capture-text", "框选识别屏幕文字或二维码"),
        ("定时截图（5秒）", "chengying://self-timer?seconds=5", "开启 5 秒倒计时截图"),
        ("录制屏幕", "chengying://record-screen", "开始录制屏幕视频或 GIF"),
        ("打开捕获历史", "chengying://open-history", "显示捕获历史画廊条"),
        ("切换桌面图标", "chengying://toggle-desktop-icons", "一键隐藏或恢复桌面图标"),
        ("恢复关闭的浮层", "chengying://restore-recently-closed", "恢复最近关闭的快捷浮层卡片")
    ]
}

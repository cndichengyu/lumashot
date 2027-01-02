import AppKit
import AVFoundation
import ChengYingCore
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case screenshots = "截图"
    case screenRecording = "录屏"
    case quickAccess = "快捷浮层"
    case annotate = "标注"
    case wallpaper = "壁纸背景"
    case shortcuts = "快捷键"
    case cloud = "云端分享"
    case advanced = "高级"

    public var id: String { rawValue }

    /// Logical sidebar groups separated by clean macOS 27 vertical spacing (no noisy section headers).
    public static let sidebarGroups: [[SettingsTab]] = [
        [.general, .screenshots, .screenRecording, .quickAccess],
        [.annotate, .wallpaper, .shortcuts],
        [.cloud, .advanced]
    ]

    public var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .screenshots: return "camera.fill"
        case .screenRecording: return "record.circle.fill"
        case .quickAccess: return "rectangle.bottomthird.inset.filled"
        case .annotate: return "pencil.tip"
        case .wallpaper: return "photo.artframe"
        case .shortcuts: return "command"
        case .cloud: return "icloud.fill"
        case .advanced: return "slider.horizontal.3"
        }
    }

    /// Authentic flat-refined macOS 27 System Settings icon palette.
    public var badgeColor: Color {
        switch self {
        case .general: return Color(hex: "#8E8E93")
        case .screenshots: return Color(hex: "#007AFF")
        case .screenRecording: return Color(hex: "#FF3B30")
        case .quickAccess: return Color(hex: "#FF9500")
        case .annotate: return Color(hex: "#34C759")
        case .wallpaper: return Color(hex: "#32ADE6")
        case .shortcuts: return Color(hex: "#AF52DE")
        case .cloud: return Color(hex: "#0A84FF")
        case .advanced: return Color(hex: "#3A3A3C")
        }
    }

    /// Signature macOS 27 Hero Card subtitle explaining each pane.
    public var subtitle: String {
        switch self {
        case .general:
            return "管理澄影的整体外观、捕获后默认动作、导出目录与文件格式等偏好设置。"
        case .screenshots:
            return "自定义框选十字准星、像素取色放大镜、冻结屏幕、定时倒计时与离线 Vision 文字识别。"
        case .screenRecording:
            return "配置硬件加速录屏画质、系统音频与麦克风、悬浮摄像头圆窗、点击波纹与按键回显。"
        case .quickAccess:
            return "调整截图和录屏完成后弹出的液态玻璃快捷浮层停靠位置、卡片尺寸与手势行为。"
        case .annotate:
            return "设置标注编辑器中的默认箭头、文字、模糊样式、智能荧光笔与 .chengying 工程保存。"
        case .wallpaper:
            return "管理窗口截图的透明背景或自动套用壁纸样式、原生阴影与自定义背景预设。"
        case .shortcuts:
            return "通过 macOS 原生全局热键随时触发截屏、长截图、OCR、录屏与历史图库。"
        case .cloud:
            return "配置零依赖本地局域网 HTTP 分享服务、自定义上传接口、访问密码与阅后即焚有效期。"
        case .advanced:
            return "查看实时物理内存占用、一键清理图像缓存、管理历史保留时长与 URL Scheme 自动化。"
        }
    }

    public var searchKeywords: [String] {
        switch self {
        case .general:
            return ["通用", "dock", "程序坞", "音效", "快门", "视网膜", "retina", "剪贴板", "自动复制", "自动保存", "导出", "目录", "文件名", "格式", "png", "jpeg", "heic"]
        case .screenshots:
            return ["截图", "准星", "十字", "放大镜", "取色", "hex", "冻结", "指针", "光标", "桌面图标", "定时", "倒计时", "ocr", "文字识别", "换行", "索引", "vision"]
        case .screenRecording:
            return ["录屏", "视频", "gif", "mp4", "帧率", "fps", "画质", "系统音频", "麦克风", "摄像头", "圆窗", "点击", "高亮", "波纹", "按键", "hud", "演播室", "studio"]
        case .quickAccess:
            return ["快捷浮层", "浮层", "停靠", "角落", "尺寸", "自动关闭", "双指", "轻扫", "手势", "显示器"]
        case .annotate:
            return ["标注", "箭头", "文字", "模糊", "马赛克", "随机", "隐私", "画笔", "平滑", "荧光笔", "工程", "chengying"]
        case .wallpaper:
            return ["壁纸", "背景", "窗口截图", "透明", "阴影", "边距", "预设", "渐变"]
        case .shortcuts:
            return ["快捷键", "热键", "carbon", "全能", "区域", "全屏", "滚动", "恢复默认"]
        case .cloud:
            return ["云端", "分享", "http", "本地服务", "端口", "接口", "同步文件夹", "密码", "阅后即焚", "有效期", "链接"]
        case .advanced:
            return ["高级", "历史", "存储", "清空", "桌面图标", "内存", "缓存", "清理", "权限", "url scheme", "自动化", "重置", "恢复"]
        }
    }

    public func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if rawValue.lowercased().contains(q) || subtitle.lowercased().contains(q) { return true }
        return searchKeywords.contains(where: { $0.lowercased().contains(q) })
    }
}

/// Authentic macOS 27 System Settings window:
/// - Full-bleed translucent `.sidebar` on the left with native traffic lights, capsule `🔍 搜索`,
///   circular app profile header, and zero-lag direct-action grouped rows (no `NSOutlineView` delay).
/// - Pure bright adaptive canvas on the right with floating Liquid Glass `< | >` back/forward capsule,
///   centered Hero Description Card, and lightweight grouped cards (no `NSTableView` Form diffing lag).
@MainActor
public final class SettingsWindowController {
    private var window: NSWindow?
    private var closeObserver: WindowCloseObserver?

    public init() {}

    public func show(
        initialTab: SettingsTab = .general,
        settingsStore: SettingsStore,
        historyStore: CaptureHistoryStore,
        cloudService: CloudShareService,
        onShortcutsChanged: @escaping () -> Void,
        onDockVisibilityChanged: @escaping (Bool) -> Void,
        onTestURLAction: @escaping (ChengYingURLAction) -> Void,
        onOpenPermissions: @escaping () -> Void
    ) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = SettingsRootView(
            initialTab: initialTab,
            settingsStore: settingsStore,
            historyStore: historyStore,
            cloudService: cloudService,
            onShortcutsChanged: onShortcutsChanged,
            onDockVisibilityChanged: onDockVisibilityChanged,
            onTestURLAction: onTestURLAction,
            onOpenPermissions: onOpenPermissions
        )

        let win = LiquidGlassHosting.makeNativeWindow(
            rootView: root,
            title: "澄影偏好设置",
            size: NSSize(width: 820, height: 640),
            minSize: NSSize(width: 720, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            hideTitlebarChrome: true
        )

        let observer = WindowCloseObserver { [weak self] in
            self?.window = nil
            self?.closeObserver = nil
            RenderMemoryPool.purgeCaches()
        }
        win.delegate = observer
        self.closeObserver = observer
        self.window = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Zero-Lag Navigation State

private final class SettingsNavState: ObservableObject {
    @Published var selectedTab: SettingsTab
    @Published var backStack: [SettingsTab] = []
    @Published var forwardStack: [SettingsTab] = []
    @Published var searchQuery: String = ""

    init(initialTab: SettingsTab) {
        self.selectedTab = initialTab
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func select(_ tab: SettingsTab, clearSearch: Bool = false) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            if clearSearch {
                searchQuery = ""
            }
            guard tab != selectedTab else { return }
            backStack.append(selectedTab)
            if backStack.count > 24 {
                backStack.removeFirst()
            }
            forwardStack.removeAll()
            selectedTab = tab
        }
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            forwardStack.append(selectedTab)
            selectedTab = prev
        }
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            backStack.append(selectedTab)
            selectedTab = next
        }
    }
}

// MARK: - Root Split Layout (Isolated Observation for Zero-Lag Switching)

private struct SettingsRootView: View {
    @StateObject private var nav: SettingsNavState

    // Non-observed references passed down ONLY to the specific panes that read them
    let settingsStore: SettingsStore
    let historyStore: CaptureHistoryStore
    let cloudService: CloudShareService
    let onShortcutsChanged: () -> Void
    let onDockVisibilityChanged: (Bool) -> Void
    let onTestURLAction: (ChengYingURLAction) -> Void
    let onOpenPermissions: () -> Void

    init(
        initialTab: SettingsTab,
        settingsStore: SettingsStore,
        historyStore: CaptureHistoryStore,
        cloudService: CloudShareService,
        onShortcutsChanged: @escaping () -> Void,
        onDockVisibilityChanged: @escaping (Bool) -> Void,
        onTestURLAction: @escaping (ChengYingURLAction) -> Void,
        onOpenPermissions: @escaping () -> Void
    ) {
        _nav = StateObject(wrappedValue: SettingsNavState(initialTab: initialTab))
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.cloudService = cloudService
        self.onShortcutsChanged = onShortcutsChanged
        self.onDockVisibilityChanged = onDockVisibilityChanged
        self.onTestURLAction = onTestURLAction
        self.onOpenPermissions = onOpenPermissions
    }

    private var trimmedQuery: String {
        nav.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredTabs: [SettingsTab] {
        SettingsTab.allCases.filter { $0.matches(query: trimmedQuery) }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarColumn
                .frame(width: 226)

            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.55))
                .frame(width: 0.75)

            detailColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.all, edges: .top)
    }

    // MARK: - Left Sidebar (macOS 27 System Settings Exact Match)

    private var sidebarColumn: some View {
        ZStack(alignment: .top) {
            VisualEffectBackground(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Native traffic light zone (draggable window titlebar strip)
                TitlebarDragView()
                    .frame(height: 40)

                // Capsule Search Pill (`🔍 搜索`) right under the traffic lights
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                    TextField("搜索", text: $nav.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !nav.searchQuery.isEmpty {
                        Button {
                            nav.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(AppleSettingsPalette.searchPillFill, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                // Scrollable App Profile Header + Grouped Sidebar Items
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        SidebarProfileHeader(
                            cloudService: cloudService,
                            isSelected: nav.selectedTab == .cloud && trimmedQuery.isEmpty,
                            onSelect: { nav.select(.cloud, clearSearch: true) }
                        )
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)

                        if !trimmedQuery.isEmpty {
                            VStack(spacing: 2) {
                                if filteredTabs.isEmpty {
                                    Text("未找到匹配的设置项")
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.vertical, 16)
                                } else {
                                    ForEach(filteredTabs) { tab in
                                        SidebarTabRow(
                                            tab: tab,
                                            isSelected: nav.selectedTab == tab,
                                            onSelect: { nav.select(tab) }
                                        )
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                        } else {
                            VStack(spacing: 14) {
                                ForEach(Array(SettingsTab.sidebarGroups.enumerated()), id: \.offset) { _, group in
                                    VStack(spacing: 2) {
                                        ForEach(group) { tab in
                                            SidebarTabRow(
                                                tab: tab,
                                                isSelected: nav.selectedTab == tab,
                                                onSelect: { nav.select(tab) }
                                            )
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
    }

    // MARK: - Right Detail Pane

    private var detailColumn: some View {
        ZStack(alignment: .top) {
            AppleSettingsPalette.detailCanvas
                .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 14) {
                    if !trimmedQuery.isEmpty && !filteredTabs.isEmpty {
                        searchMatchesCard
                    }

                    AppleSettingsHeroCard(
                        symbol: nav.selectedTab.symbol,
                        color: nav.selectedTab.badgeColor,
                        title: nav.selectedTab.rawValue,
                        subtitle: nav.selectedTab.subtitle
                    )

                    activeTabContent
                }
                .padding(.top, 58)
                .padding(.horizontal, 22)
                .padding(.bottom, 28)
            }
            .liquidScrollEdgeSoft()

            // Top floating bar: draggable strip + authentic macOS 27 Liquid Glass `< | >` capsule
            ZStack(alignment: .leading) {
                TitlebarDragView()

                LiquidGlassContainer(spacing: 0) {
                    HStack(spacing: 0) {
                        Button {
                            nav.goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.primary.opacity(nav.canGoBack ? 0.85 : 0.28))
                                .frame(width: 32, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!nav.canGoBack)
                        .help("返回")

                        Rectangle()
                            .fill(Color.primary.opacity(0.14))
                            .frame(width: 0.75, height: 15)

                        Button {
                            nav.goForward()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.primary.opacity(nav.canGoForward ? 0.85 : 0.28))
                                .frame(width: 32, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!nav.canGoForward)
                        .help("前进")
                    }
                    .padding(.horizontal, 3)
                    .liquidGlassSurface(in: Capsule(), interactive: true)
                }
                .padding(.leading, 18)
            }
            .frame(height: 52)
        }
    }

    @ViewBuilder
    private var searchMatchesCard: some View {
        AppleSettingsCard {
            ForEach(Array(filteredTabs.enumerated()), id: \.element.id) { idx, tab in
                if idx > 0 {
                    AppleSettingsRowDivider(insetIcon: true)
                }
                Button {
                    nav.select(tab, clearSearch: true)
                } label: {
                    AppleSettingsRow(
                        tab.rawValue,
                        subtitle: tab.subtitle,
                        symbol: tab.symbol,
                        iconColor: tab.badgeColor
                    ) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary.opacity(0.65))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var activeTabContent: some View {
        switch nav.selectedTab {
        case .general:
            GeneralSettingsPane(
                settingsStore: settingsStore,
                onDockVisibilityChanged: onDockVisibilityChanged
            )
        case .screenshots:
            ScreenshotsSettingsPane(settingsStore: settingsStore)
        case .screenRecording:
            ScreenRecordingSettingsPane(settingsStore: settingsStore)
        case .quickAccess:
            QuickAccessSettingsPane(settingsStore: settingsStore)
        case .annotate:
            AnnotateSettingsPane(settingsStore: settingsStore)
        case .wallpaper:
            WallpaperSettingsPane(settingsStore: settingsStore)
        case .shortcuts:
            ShortcutsSettingsPane(
                settingsStore: settingsStore,
                onShortcutsChanged: onShortcutsChanged
            )
        case .cloud:
            CloudSettingsPane(
                settingsStore: settingsStore,
                cloudService: cloudService
            )
        case .advanced:
            AdvancedSettingsPane(
                settingsStore: settingsStore,
                historyStore: historyStore,
                onShortcutsChanged: onShortcutsChanged,
                onTestURLAction: onTestURLAction,
                onOpenPermissions: onOpenPermissions
            )
        }
    }
}

// MARK: - Sidebar Subviews (Ultra-Lightweight, Zero Hover/Selection Lag)

private final class HoverStateHolder: ObservableObject {
    @Published var isHovering: Bool = false
}

private struct SidebarProfileHeader: View {
    @ObservedObject var cloudService: CloudShareService
    let isSelected: Bool
    let onSelect: () -> Void
    @StateObject private var hover = HoverStateHolder()

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                AppleSettingsIconBadge(
                    symbol: "viewfinder",
                    color: Color(hex: "#007AFF"),
                    size: 36,
                    isCircular: true
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("澄影")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(cloudService.isServerRunning ? "本地云端 :\(cloudService.boundPort)" : "纯原生 · 低内存模式")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? AppleSettingsPalette.sidebarSelectedFill : (hover.isHovering ? AppleSettingsPalette.sidebarHoverFill : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovering = $0 }
    }
}

private struct SidebarTabRow: View {
    let tab: SettingsTab
    let isSelected: Bool
    let onSelect: () -> Void
    @StateObject private var hover = HoverStateHolder()

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 9) {
                AppleSettingsIconBadge(symbol: tab.symbol, color: tab.badgeColor, size: 20)
                Text(tab.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? AppleSettingsPalette.sidebarSelectedFill : (hover.isHovering ? AppleSettingsPalette.sidebarHoverFill : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovering = $0 }
    }
}

// MARK: - Pane 1: 通用

private struct GeneralSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore
    let onDockVisibilityChanged: (Bool) -> Void

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsCard {
                AppleSettingsRow("在程序坞中显示澄影", symbol: "dock.rectangle", iconColor: Color(hex: "#007AFF")) {
                    Toggle("", isOn: $settingsStore.settings.showInDock)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .onChange(of: settingsStore.settings.showInDock) { _, val in
                            onDockVisibilityChanged(val)
                        }
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("播放快门与复制提示音效", symbol: "speaker.wave.2.fill", iconColor: Color(hex: "#FF2D55")) {
                    Toggle("", isOn: $settingsStore.settings.playSounds)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("使用视网膜 2x 高清分辨率截图", symbol: "display", iconColor: Color(hex: "#5856D6")) {
                    Toggle("", isOn: $settingsStore.settings.retinaScale2x)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            AppleSettingsSectionHeader("捕获完成后")
            AppleSettingsCard {
                AppleSettingsRow("显示快捷预览浮层", symbol: "rectangle.bottomthird.inset.filled", iconColor: Color(hex: "#FF9500")) {
                    Toggle("", isOn: $settingsStore.settings.showQuickAccessAfterCapture)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("自动复制截图到剪贴板", symbol: "doc.on.clipboard.fill", iconColor: Color(hex: "#34C759")) {
                    Toggle("", isOn: $settingsStore.settings.autoCopyAfterCapture)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("自动保存截图到导出目录", symbol: "square.and.arrow.down.fill", iconColor: Color(hex: "#0A84FF")) {
                    Toggle("", isOn: $settingsStore.settings.autoSaveAfterCapture)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            AppleSettingsSectionHeader("导出与文件格式")
            AppleSettingsCard {
                AppleSettingsRow(
                    "导出目录",
                    subtitle: settingsStore.settings.exportDirectoryPath,
                    symbol: "folder.fill",
                    iconColor: Color(hex: "#32ADE6")
                ) {
                    Button("选择…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let url = panel.url {
                            settingsStore.settings.exportDirectoryPath = url.path
                        }
                    }
                    .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("文件名模板", symbol: "textformat", iconColor: Color(hex: "#8E8E93")) {
                    TextField("文件名模板", text: $settingsStore.settings.filenameTemplate)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 220)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("图片格式", symbol: "photo.fill", iconColor: Color(hex: "#AF52DE")) {
                    Picker("", selection: $settingsStore.settings.imageFormat) {
                        ForEach(ImageExportFormat.allCases) { f in Text(f.displayName).tag(f) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }
        }
    }
}

// MARK: - Pane 2: 截图

private struct ScreenshotsSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsSectionHeader("框选辅助")
            AppleSettingsCard {
                AppleSettingsRow("显示精准十字准星", symbol: "plus.viewfinder", iconColor: Color(hex: "#007AFF")) {
                    Toggle("", isOn: $settingsStore.settings.showCrosshair)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("显示像素级放大镜与 #HEX 取色", symbol: "eyedropper", iconColor: Color(hex: "#AF52DE")) {
                    Toggle("", isOn: $settingsStore.settings.showMagnifier)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("区域截图时自动冻结屏幕画面", symbol: "snowflake", iconColor: Color(hex: "#32ADE6")) {
                    Toggle("", isOn: $settingsStore.settings.freezeScreen)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("截图中显示鼠标指针", symbol: "cursorarrow", iconColor: Color(hex: "#3A3A3C")) {
                    Toggle("", isOn: $settingsStore.settings.showCursorInScreenshots)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("截图时自动隐藏桌面图标", symbol: "eye.slash.fill", iconColor: Color(hex: "#FF9500")) {
                    Toggle("", isOn: $settingsStore.settings.autoHideDesktopIconsForScreenshots)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("默认定时截图倒计时", symbol: "timer", iconColor: Color(hex: "#FF3B30")) {
                    HStack(spacing: 8) {
                        Text("\(settingsStore.settings.selfTimerSeconds) 秒")
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundColor(.secondary)
                        Stepper("", value: $settingsStore.settings.selfTimerSeconds, in: 1...30)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                }
            }

            AppleSettingsSectionHeader("文字识别 (OCR)")
            AppleSettingsCard {
                AppleSettingsRow("复制识别文本时保留原有换行", symbol: "text.viewfinder", iconColor: Color(hex: "#34C759")) {
                    Toggle("", isOn: $settingsStore.settings.ocrPreserveLineBreaks)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("截图后后台自动 OCR 建索引", symbol: "magnifyingglass", iconColor: Color(hex: "#007AFF")) {
                    Toggle("", isOn: $settingsStore.settings.ocrAutoIndexHistoryInBackground)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            AppleSettingsFooterText("100% 本地离线运行，并在独立短生命周期 Apple Vision 子进程中执行；识别完成立即由系统回收权重内存，保持主进程超低常驻内存。")
        }
    }
}

// MARK: - Pane 3: 录屏

private struct ScreenRecordingSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsSectionHeader("视频与格式")
            AppleSettingsCard {
                AppleSettingsRow("默认导出格式", symbol: "film.fill", iconColor: Color(hex: "#FF3B30")) {
                    Picker("", selection: $settingsStore.settings.recordingFormat) {
                        ForEach(RecordingFormat.allCases) { f in Text(f.displayName).tag(f) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("帧率", symbol: "speedometer", iconColor: Color(hex: "#FF9500")) {
                    Picker("", selection: $settingsStore.settings.recordingFPS) {
                        Text("15 FPS").tag(15)
                        Text("24 FPS").tag(24)
                        Text("30 FPS").tag(30)
                        Text("60 FPS").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("画质", symbol: "sparkles", iconColor: Color(hex: "#AF52DE")) {
                    Picker("", selection: $settingsStore.settings.recordingQuality) {
                        ForEach(RecordingQuality.allCases) { q in Text(q.displayName).tag(q) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }

            AppleSettingsSectionHeader("音频与摄像头")
            AppleSettingsCard {
                AppleSettingsRow("录制电脑系统音频", symbol: "speaker.wave.2.fill", iconColor: Color(hex: "#FF2D55")) {
                    Toggle("", isOn: $settingsStore.settings.recordSystemAudio)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("录制麦克风人声", symbol: "mic.fill", iconColor: Color(hex: "#FF9500")) {
                    Toggle("", isOn: $settingsStore.settings.recordMicrophone)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("显示悬浮摄像头圆窗", symbol: "video.fill", iconColor: Color(hex: "#34C759")) {
                    Toggle("", isOn: $settingsStore.settings.recordCamera)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("摄像头形状") {
                    Picker("", selection: $settingsStore.settings.webcamShape) {
                        ForEach(WebcamShape.allCases) { s in Text(s.displayName).tag(s) }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                AppleSettingsRowDivider()
                AppleSettingsRow("摄像头位置") {
                    Picker("", selection: $settingsStore.settings.webcamPosition) {
                        ForEach(WebcamPosition.allCases) { p in Text(p.displayName).tag(p) }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
            }

            AppleSettingsSectionHeader("光标、点击与按键")
            AppleSettingsCard {
                AppleSettingsRow("录屏时显示鼠标光标", symbol: "cursorarrow", iconColor: Color(hex: "#3A3A3C")) {
                    Toggle("", isOn: $settingsStore.settings.showCursorInRecording)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("高亮显示鼠标点击", symbol: "cursorarrow.click.2", iconColor: Color(hex: "#007AFF")) {
                    Toggle("", isOn: $settingsStore.settings.highlightClicks)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                if settingsStore.settings.highlightClicks {
                    AppleSettingsRowDivider()
                    AppleSettingsRow("点击高亮样式") {
                        Picker("", selection: $settingsStore.settings.clickHighlightStyle) {
                            ForEach(ClickHighlightStyle.allCases) { s in Text(s.displayName).tag(s) }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    }
                    AppleSettingsRowDivider()
                    AppleSettingsRow("波纹扩散动画") {
                        Toggle("", isOn: $settingsStore.settings.clickHighlightAnimated)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("显示实时按键 HUD", symbol: "keyboard.fill", iconColor: Color(hex: "#5856D6")) {
                    Toggle("", isOn: $settingsStore.settings.showKeystrokes)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                if settingsStore.settings.showKeystrokes {
                    AppleSettingsRowDivider()
                    AppleSettingsRow("按键外观") {
                        Picker("", selection: $settingsStore.settings.keystrokeStyle) {
                            ForEach(KeystrokeStyle.allCases) { s in Text(s.displayName).tag(s) }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                    AppleSettingsRowDivider()
                    AppleSettingsRow("按键位置") {
                        Picker("", selection: $settingsStore.settings.keystrokePosition) {
                            ForEach(KeystrokePosition.allCases) { p in Text(p.displayName).tag(p) }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                    AppleSettingsRowDivider()
                    AppleSettingsRow("仅显示组合快捷键（⌘ / ⌥ / ⌃）") {
                        Toggle("", isOn: $settingsStore.settings.keystrokeOnlyCommandKeys)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }

            AppleSettingsSectionHeader("录屏工作流")
            AppleSettingsCard {
                AppleSettingsRow("录屏期间自动隐藏桌面图标", symbol: "eye.slash.fill", iconColor: Color(hex: "#8E8E93")) {
                    Toggle("", isOn: $settingsStore.settings.autoHideDesktopIconsForRecording)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("停止录屏后自动打开演播室编辑器", symbol: "wand.and.stars", iconColor: Color(hex: "#007AFF")) {
                    Toggle("", isOn: $settingsStore.settings.autoOpenStudioAfterRecording)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Pane 4: 快捷浮层

private struct QuickAccessSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsSectionHeader("浮层布局")
            AppleSettingsCard {
                AppleSettingsRow("停靠位置", symbol: "rectangle.inset.bottomleft.filled", iconColor: Color(hex: "#FF9500")) {
                    Picker("", selection: $settingsStore.settings.overlayCorner) {
                        ForEach(OverlayCorner.allCases) { c in Text(c.displayName).tag(c) }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("卡片尺寸", symbol: "arrow.up.left.and.arrow.down.right", iconColor: Color(hex: "#007AFF")) {
                    Picker("", selection: $settingsStore.settings.overlaySize) {
                        ForEach(OverlaySize.allCases) { s in Text(s.displayName).tag(s) }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("自动关闭", symbol: "clock.fill", iconColor: Color(hex: "#5856D6")) {
                    Picker("", selection: $settingsStore.settings.overlayAutoCloseSeconds) {
                        Text("不自动关闭").tag(0)
                        Text("5 秒后").tag(5)
                        Text("10 秒后").tag(10)
                        Text("30 秒后").tag(30)
                        Text("60 秒后").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
            }

            AppleSettingsSectionHeader("交互与多显示器")
            AppleSettingsCard {
                AppleSettingsRow("在浮层上显示尺寸与文件大小", symbol: "info.circle.fill", iconColor: Color(hex: "#32ADE6")) {
                    Toggle("", isOn: $settingsStore.settings.overlayShowFileInfo)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("支持双指轻扫手势关闭浮层", symbol: "hand.draw.fill", iconColor: Color(hex: "#34C759")) {
                    Toggle("", isOn: $settingsStore.settings.overlaySwipeToDismiss)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("在鼠标所在的显示器上弹出", symbol: "display.2", iconColor: Color(hex: "#8E8E93")) {
                    Toggle("", isOn: $settingsStore.settings.overlayOnCursorDisplay)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Pane 5: 标注

private struct AnnotateSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsSectionHeader("默认工具样式")
            AppleSettingsCard {
                AppleSettingsRow("默认箭头样式", symbol: "arrow.up.right", iconColor: Color(hex: "#34C759")) {
                    Picker("", selection: $settingsStore.settings.defaultArrowStyle) {
                        ForEach(ArrowStyle.allCases) { s in Text(s.displayName).tag(s) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("默认文字样式", symbol: "textformat.abc", iconColor: Color(hex: "#007AFF")) {
                    Picker("", selection: $settingsStore.settings.defaultTextStyle) {
                        ForEach(TextAnnotationStyle.allCases) { s in Text(s.displayName).tag(s) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("默认模糊模式", symbol: "checkerboard.rectangle", iconColor: Color(hex: "#8E8E93")) {
                    Picker("", selection: $settingsStore.settings.defaultBlurMode) {
                        ForEach(BlurMode.allCases) { m in Text(m.displayName).tag(m) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }

            AppleSettingsSectionHeader("智能与隐私增强")
            AppleSettingsCard {
                AppleSettingsRow("自动平滑手绘画笔笔触", symbol: "scribble.variable", iconColor: Color(hex: "#FF9500")) {
                    Toggle("", isOn: $settingsStore.settings.smoothPencilStrokes)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("荧光笔自动检测文字行高 (Vision)", symbol: "highlighter", iconColor: Color(hex: "#FFCC00")) {
                    Toggle("", isOn: $settingsStore.settings.smartHighlighterTextDetection)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("马赛克启用随机块扰动防还原", symbol: "lock.shield.fill", iconColor: Color(hex: "#FF3B30")) {
                    Toggle("", isOn: $settingsStore.settings.randomizePixelate)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("同步保存可二次编辑的 .chengying 工程", symbol: "doc.badge.gearshape.fill", iconColor: Color(hex: "#5856D6")) {
                    Toggle("", isOn: $settingsStore.settings.autoSaveChengYingProjects)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Pane 6: 壁纸背景

private struct WallpaperSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsSectionHeader("窗口截图背景")
            AppleSettingsCard {
                AppleSettingsRow("背景样式", symbol: "macwindow", iconColor: Color(hex: "#32ADE6")) {
                    Picker("", selection: $settingsStore.settings.windowCaptureStyle) {
                        Text("透明背景").tag(WindowCaptureStyle.transparent)
                        Text("套用壁纸").tag(WindowCaptureStyle.withBackground)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("保留 macOS 原生窗口阴影", symbol: "shadow", iconColor: Color(hex: "#8E8E93")) {
                    Toggle("", isOn: $settingsStore.settings.windowCaptureIncludeShadow)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("窗口背景外边距", symbol: "arrow.up.left.and.down.right.magnifyingglass", iconColor: Color(hex: "#007AFF")) {
                    HStack(spacing: 8) {
                        Slider(value: $settingsStore.settings.windowCapturePadding, in: 0...140)
                            .frame(width: 150)
                        Text("\(Int(settingsStore.settings.windowCapturePadding)) px")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }

            AppleSettingsSectionHeader("已保存的背景预设 (\(settingsStore.settings.backgroundPresets.count))")
            AppleSettingsCard {
                if settingsStore.settings.backgroundPresets.isEmpty {
                    AppleSettingsRow("暂无自定义背景预设", subtitle: "可在标注编辑器的右侧「背景工作室」中一键保存预设。") {
                        EmptyView()
                    }
                } else {
                    ForEach(Array(settingsStore.settings.backgroundPresets.enumerated()), id: \.element.id) { idx, preset in
                        if idx > 0 {
                            AppleSettingsRowDivider()
                        }
                        AppleSettingsRow(preset.name, subtitle: preset.configuration.kind.rawValue) {
                            Button("删除", role: .destructive) {
                                settingsStore.deleteBackgroundPreset(id: preset.id)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Pane 7: 快捷键

private final class ShortcutsLocalState: ObservableObject {
    @Published var recordingAction: ShortcutAction?
}

private struct ShortcutsSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore
    let onShortcutsChanged: () -> Void
    @StateObject private var local = ShortcutsLocalState()

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsCard {
                ForEach(Array(ShortcutAction.allCases.enumerated()), id: \.element.id) { idx, action in
                    if idx > 0 {
                        AppleSettingsRowDivider()
                    }
                    AppleSettingsRow(action.displayName) {
                        ShortcutRecorderButton(
                            binding: settingsStore.settings.shortcuts[action],
                            isRecording: local.recordingAction == action,
                            onStartRecording: { local.recordingAction = action },
                            onRecorded: { newBinding in
                                settingsStore.settings.shortcuts[action] = newBinding
                                local.recordingAction = nil
                                onShortcutsChanged()
                            },
                            onClear: {
                                settingsStore.settings.shortcuts.removeValue(forKey: action)
                                local.recordingAction = nil
                                onShortcutsChanged()
                            }
                        )
                    }
                }
            }

            HStack {
                Text("基于 macOS Carbon 原生注册，无需辅助功能权限即可在任意应用中触发。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                Spacer()
                Button("恢复默认快捷键") {
                    settingsStore.resetShortcuts()
                    onShortcutsChanged()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
        }
    }
}

// MARK: - Pane 8: 云端分享

private struct CloudSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var cloudService: CloudShareService

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsSectionHeader("分享服务")
            AppleSettingsCard {
                AppleSettingsRow("云端分享方式", symbol: "icloud.and.arrow.up.fill", iconColor: Color(hex: "#0A84FF")) {
                    Picker("", selection: $settingsStore.settings.cloudProvider) {
                        ForEach(CloudProviderMode.allCases) { mode in Text(mode.displayName).tag(mode) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
                AppleSettingsRowDivider(insetIcon: true)

                if settingsStore.settings.cloudProvider == .localShareServer {
                    AppleSettingsRow(
                        "本地 HTTP 服务",
                        subtitle: cloudService.isServerRunning ? "运行中 · 端口 :\(cloudService.boundPort)" : "当前已停止",
                        symbol: "network",
                        iconColor: cloudService.isServerRunning ? Color(hex: "#34C759") : Color(hex: "#8E8E93")
                    ) {
                        Button(cloudService.isServerRunning ? "停止" : "启动") {
                            if cloudService.isServerRunning {
                                cloudService.stopLocalServer()
                            } else {
                                Task {
                                    _ = try? await cloudService.startLocalServer(port: settingsStore.settings.cloudServerPort)
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                } else if settingsStore.settings.cloudProvider == .customEndpoint {
                    AppleSettingsRow("上传接口 URL", symbol: "link", iconColor: Color(hex: "#007AFF")) {
                        TextField("https://...", text: $settingsStore.settings.cloudCustomEndpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .frame(width: 240)
                    }
                    AppleSettingsRowDivider(insetIcon: true)
                    AppleSettingsRow("Authorization 请求头", symbol: "key.fill", iconColor: Color(hex: "#FF9500")) {
                        TextField("可选", text: $settingsStore.settings.cloudCustomAuthHeader)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .frame(width: 240)
                    }
                } else {
                    AppleSettingsRow(
                        "同步文件夹",
                        subtitle: settingsStore.settings.cloudSyncedFolderPath,
                        symbol: "folder.badge.person.crop",
                        iconColor: Color(hex: "#32ADE6")
                    ) {
                        Button("浏览…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            if panel.runModal() == .OK, let url = panel.url {
                                settingsStore.settings.cloudSyncedFolderPath = url.path
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            AppleSettingsSectionHeader("安全与阅后即焚")
            AppleSettingsCard {
                AppleSettingsRow("默认访问密码", subtitle: "留空则生成公开链接", symbol: "lock.fill", iconColor: Color(hex: "#FF9500")) {
                    SecureField("留空公开", text: $settingsStore.settings.cloudDefaultPassword)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("默认链接有效期", symbol: "flame.fill", iconColor: Color(hex: "#FF3B30")) {
                    Picker("", selection: $settingsStore.settings.cloudDefaultExpiry) {
                        ForEach(CloudExpiryOption.allCases) { opt in Text(opt.displayName).tag(opt) }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("上传后自动复制分享链接", symbol: "doc.on.doc.fill", iconColor: Color(hex: "#34C759")) {
                    Toggle("", isOn: $settingsStore.settings.cloudCopyLinkAfterUpload)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            if !cloudService.sharedItems.isEmpty {
                AppleSettingsSectionHeader("已生成的分享链接 (\(cloudService.sharedItems.count))")
                AppleSettingsCard {
                    ForEach(Array(cloudService.sharedItems.prefix(8).enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 {
                            AppleSettingsRowDivider()
                        }
                        AppleSettingsRow(
                            item.title,
                            subtitle: item.shareURL + (item.isPasswordProtected ? " · 已加密" : "") + (item.isExpired ? " · 已过期" : "")
                        ) {
                            HStack(spacing: 6) {
                                Button("复制") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(item.shareURL, forType: .string)
                                }
                                .controlSize(.small)
                                Button("撤销", role: .destructive) {
                                    cloudService.revokeShare(id: item.id)
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Pane 9: 高级

private final class AdvancedMemoryState: ObservableObject {
    @Published var currentFootprintMB: Double = MemoryDiagnostics.currentFootprintMB()
}

private struct AdvancedSettingsPane: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var historyStore: CaptureHistoryStore
    let onShortcutsChanged: () -> Void
    let onTestURLAction: (ChengYingURLAction) -> Void
    let onOpenPermissions: () -> Void
    @StateObject private var mem = AdvancedMemoryState()

    var body: some View {
        VStack(spacing: 14) {
            AppleSettingsSectionHeader("捕获历史与桌面")
            AppleSettingsCard {
                AppleSettingsRow("历史保留时长", symbol: "clock.arrow.circlepath", iconColor: Color(hex: "#007AFF")) {
                    Picker("", selection: $settingsStore.settings.historyRetention) {
                        ForEach(HistoryRetention.allCases) { r in Text(r.displayName).tag(r) }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow(
                    "当前存储占用",
                    subtitle: "\(historyStore.items.count) 项 · \(ByteCountFormatter.string(fromByteCount: historyStore.totalStorageBytes, countStyle: .file))",
                    symbol: "internaldrive.fill",
                    iconColor: Color(hex: "#8E8E93")
                ) {
                    Button("清空历史", role: .destructive) {
                        historyStore.clearAll()
                    }
                    .controlSize(.small)
                }
                AppleSettingsRowDivider(insetIcon: true)
                AppleSettingsRow("隐藏桌面图标方式", symbol: "desktopcomputer", iconColor: Color(hex: "#5856D6")) {
                    Picker("", selection: $settingsStore.settings.desktopIconHideMethod) {
                        ForEach(DesktopIconHideMethod.allCases) { m in Text(m.displayName).tag(m) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }

            AppleSettingsSectionHeader("内存与缓存治理")
            AppleSettingsCard {
                AppleSettingsRow(
                    "当前物理内存占用",
                    subtitle: "按 Mach phys_footprint 实时统计",
                    symbol: "memorychip.fill",
                    iconColor: Color(hex: "#34C759")
                ) {
                    HStack(spacing: 8) {
                        Text(String(format: "%.1f MB", mem.currentFootprintMB))
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        Button("刷新") {
                            mem.currentFootprintMB = MemoryDiagnostics.currentFootprintMB()
                        }
                        .controlSize(.small)
                        Button("立即清理") {
                            RenderMemoryPool.purgeCaches()
                            BoundedThumbnailCache.shared.purge()
                            mem.currentFootprintMB = MemoryDiagnostics.currentFootprintMB()
                        }
                        .controlSize(.small)
                        .liquidGlassButton(prominent: true, tint: Color(hex: "#007AFF"))
                    }
                }
                AppleSettingsRowDivider(insetIcon: true)
                Button(action: onOpenPermissions) {
                    AppleSettingsRow("系统权限状态", subtitle: "检查录屏、辅助功能、摄像头与麦克风授权", symbol: "hand.raised.fill", iconColor: Color(hex: "#007AFF")) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary.opacity(0.65))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            AppleSettingsFooterText("OCR 在独立短生命周期子进程中运行；缩略图缓存上限锁死 24 MB；CoreImage 已禁用中间纹理驻留；关闭窗口即刻彻底释放所有位图与控制器。")

            AppleSettingsSectionHeader("链接自动化接口 (chengying://)")
            AppleSettingsCard {
                ForEach(Array(URLSchemeRouter.documentedEndpoints.enumerated()), id: \.element.url) { idx, ep in
                    if idx > 0 {
                        AppleSettingsRowDivider()
                    }
                    AppleSettingsRow(ep.title, subtitle: ep.url) {
                        Button("测试") {
                            if let url = URL(string: ep.url), let action = URLSchemeRouter.parse(url: url) {
                                onTestURLAction(action)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            AppleSettingsCard {
                AppleSettingsRow("重置所有偏好设置", subtitle: "将全部选项恢复为出厂默认值", symbol: "arrow.counterclockwise", iconColor: Color(hex: "#FF3B30")) {
                    Button("恢复默认", role: .destructive) {
                        settingsStore.resetAll()
                        onShortcutsChanged()
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Shortcut Recorder Control

private final class ShortcutMonitorHolder: ObservableObject {
    var monitor: Any?
}

private struct ShortcutRecorderButton: View {
    let binding: ShortcutBinding?
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onRecorded: (ShortcutBinding) -> Void
    let onClear: () -> Void

    @StateObject private var holder = ShortcutMonitorHolder()

    var body: some View {
        HStack(spacing: 6) {
            Button {
                onStartRecording()
                startListening()
            } label: {
                Text(isRecording ? "按下快捷键…" : (binding?.formattedShortcut ?? "未设置"))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(isRecording ? .white : .primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(isRecording ? Color(hex: "#007AFF") : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)

            if binding != nil {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .onDisappear { stopListening() }
    }

    private static let functionKeyNames: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4",
        96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    private func startListening() {
        stopListening()
        holder.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopListening()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let fnName = Self.functionKeyNames[event.keyCode]
            // Allow single Function Keys (F1-F12) without modifiers, or any modifier shortcut
            guard !flags.isEmpty || fnName != nil else { return nil }
            var mods: UInt32 = 0
            if flags.contains(.command) { mods |= ShortcutBinding.cmdFlag }
            if flags.contains(.shift) { mods |= ShortcutBinding.shiftFlag }
            if flags.contains(.option) { mods |= ShortcutBinding.optionFlag }
            if flags.contains(.control) { mods |= ShortcutBinding.controlFlag }
            let char = (event.charactersIgnoringModifiers ?? "").uppercased()
            let label = fnName ?? (char.isEmpty ? "K\(event.keyCode)" : char)
            let newBinding = ShortcutBinding(keyCode: UInt32(event.keyCode), modifiers: mods, keyDisplay: label)
            stopListening()
            onRecorded(newBinding)
            return nil
        }
    }

    private func stopListening() {
        if let m = holder.monitor {
            NSEvent.removeMonitor(m)
            holder.monitor = nil
        }
    }
}

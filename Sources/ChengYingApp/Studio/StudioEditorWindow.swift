import AppKit
import AVFoundation
import Combine
import ChengYingCore
import SwiftUI
import UniformTypeIdentifiers

public struct StudioEditorCallbacks {
    public var onExportCompleted: (URL, RecordingFormat, Int, Int, TimeInterval) -> Void
    public var onCloudUploadVideo: (URL, String) -> Void
}

enum StudioInspectorTab: String, CaseIterable, Identifiable {
    case cursor
    case background
    case audio
    case webcam
    case trim
    case effects

    var id: String { rawValue }
    var title: String {
        switch self {
        case .cursor: return "光标"
        case .background: return "背景"
        case .audio: return "音频"
        case .webcam: return "摄像头"
        case .trim: return "剪辑"
        case .effects: return "特效"
        }
    }
    var symbol: String {
        switch self {
        case .cursor: return "cursorarrow"
        case .background: return "photo.artframe"
        case .audio: return "speaker.wave.2.fill"
        case .webcam: return "video.fill"
        case .trim: return "scissors"
        case .effects: return "sparkles"
        }
    }
}

@MainActor
final class StudioEditorViewModel: ObservableObject {
    @Published var project: StudioProject
    @Published var activeTab: StudioInspectorTab = .cursor
    @Published var showInspector: Bool = true
    @Published var currentTime: TimeInterval = 0
    @Published var isPlaying: Bool = false
    @Published var previewImage: CGImage?
    @Published var timelineThumbnails: [NSImage] = []
    @Published var selectedZoomID: UUID?
    @Published var isExporting: Bool = false
    @Published var exportProgress: Double = 0
    @Published var showExportSheet: Bool = false
    @Published var exportFormat: RecordingFormat = .mp4
    @Published var exportFPS: Int = 30
    @Published var exportQuality: RecordingQuality = .high
    @Published var statusBanner: String?

    private let asset: AVURLAsset
    private let imageGenerator: AVAssetImageGenerator
    private var playTimer: Timer?
    let totalDuration: TimeInterval

    init(project: StudioProject) {
        self.project = project
        self.asset = AVURLAsset(url: project.videoURL)
        self.imageGenerator = AVAssetImageGenerator(asset: asset)
        self.imageGenerator.appliesPreferredTrackTransform = true
        self.imageGenerator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        self.imageGenerator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        self.totalDuration = max(project.telemetry.duration, 0.5)

        generateTimelineThumbnails()
        refreshPreviewFrame()
    }

    func togglePlay() {
        isPlaying.toggle()
        if isPlaying {
            playTimer?.invalidate()
            playTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isPlaying else { return }
                    var next = self.currentTime + (1.0 / 24.0)
                    for cut in self.project.cutSegments {
                        if next >= cut.startTime && next < cut.endTime {
                            next = cut.endTime
                        }
                    }
                    if next >= self.project.trimEnd {
                        next = self.project.trimStart
                    }
                    self.currentTime = next
                    self.refreshPreviewFrame()
                }
            }
        } else {
            playTimer?.invalidate()
            playTimer = nil
        }
    }

    func stopPlayback() {
        isPlaying = false
        playTimer?.invalidate()
        playTimer = nil
    }

    func clearMemory() {
        stopPlayback()
        previewImage = nil
        timelineThumbnails.removeAll(keepingCapacity: false)
        RenderMemoryPool.purgeCaches()
    }

    func seek(to time: TimeInterval) {
        currentTime = min(max(time, 0), totalDuration)
        refreshPreviewFrame()
    }

    func refreshPreviewFrame() {
        let t = currentTime
        let proj = project
        let cm = CMTime(seconds: t, preferredTimescale: 600)
        if let src = try? imageGenerator.copyCGImage(at: cm, actualTime: nil) {
            let previewSize = CGSize(width: 960, height: 560)
            previewImage = StudioVideoExporter.renderStudioFrame(
                sourceFrame: src,
                at: t,
                project: proj,
                outputSize: previewSize
            )
        }
    }

    func applyAutoSmartZooms() {
        let generated = StudioVideoExporter.generateAutoSmartZooms(from: project.telemetry)
        if generated.isEmpty {
            let mid = totalDuration * 0.5
            project.zoomSegments = [ZoomSegment(startTime: max(0, mid - 1.2), endTime: min(totalDuration, mid + 1.2), scale: 1.75)]
        } else {
            project.zoomSegments = generated
        }
        selectedZoomID = project.zoomSegments.first?.id
        refreshPreviewFrame()
    }

    func addZoomAtPlayhead() {
        let start = max(0, currentTime)
        let end = min(totalDuration, start + min(2.4, totalDuration * 0.35))
        let seg = ZoomSegment(startTime: start, endTime: max(start + 0.4, end), scale: 1.8)
        project.zoomSegments.append(seg)
        selectedZoomID = seg.id
        refreshPreviewFrame()
    }

    func addCutAtPlayhead() {
        let start = max(project.trimStart, currentTime)
        let end = min(project.trimEnd, start + min(2.0, totalDuration * 0.25))
        guard end - start > 0.15 else { return }
        project.cutSegments.append(CutSegment(startTime: start, endTime: end))
    }

    private func generateTimelineThumbnails() {
        let count = 12
        let dur = totalDuration
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 160, height: 96)

        Task.detached(priority: .utility) {
            var images: [NSImage] = []
            for i in 0..<count {
                let t = dur * Double(i) / Double(max(count - 1, 1))
                if let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) {
                    images.append(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                }
            }
            let finished = images
            await MainActor.run { [weak self] in
                self?.timelineThumbnails = finished
            }
        }
    }
}

/// Native macOS 26 / 27 dark video editor:
/// - `NSHostingController` + native `.toolbar` unified Liquid Glass buttons
/// - Native `.inspector(isPresented:)` trailing panel with grouped `.formStyle(.grouped)` controls
/// - Edge-to-edge stage with floating Liquid Glass transport pill & concentric floating Timeline Dock.
@MainActor
public final class StudioEditorWindowManager {
    private var openWindows: [UUID: NSWindow] = [:]
    private var closeObservers: [UUID: WindowCloseObserver] = [:]

    public init() {}

    public func openStudio(
        project: StudioProject,
        settingsStore: SettingsStore,
        callbacks: StudioEditorCallbacks
    ) {
        let vm = StudioEditorViewModel(project: project)
        let windowID = UUID()

        let root = StudioEditorRootView(
            vm: vm,
            settingsStore: settingsStore,
            callbacks: callbacks
        )

        let win = LiquidGlassHosting.makeNativeWindow(
            rootView: root,
            title: project.title,
            size: NSSize(width: 1260, height: 820),
            minSize: NSSize(width: 980, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            toolbarStyle: .unified,
            darkAppearance: true
        )

        let observer = WindowCloseObserver { [weak self, weak vm] in
            vm?.clearMemory()
            self?.openWindows.removeValue(forKey: windowID)
            self?.closeObservers.removeValue(forKey: windowID)
            RenderMemoryPool.purgeCaches()
        }
        win.delegate = observer
        closeObservers[windowID] = observer
        openWindows[windowID] = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct StudioEditorRootView: View {
    @ObservedObject var vm: StudioEditorViewModel
    @ObservedObject var settingsStore: SettingsStore
    let callbacks: StudioEditorCallbacks

    var body: some View {
        ZStack {
            StudioCanvasBackdrop(isDark: true)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                // Full-bleed preview stage
                ZStack {
                    if let img = vm.previewImage {
                        Image(decorative: img, scale: 1.0)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .concentricClip(fallbackRadius: 14)
                            .shadow(color: .black.opacity(0.48), radius: 26, y: 12)
                    } else {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.white.opacity(0.05))
                            .overlay(ProgressView())
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Floating Liquid Glass Transport Capsule
                LiquidGlassContainer(spacing: 12) {
                    HStack(spacing: 16) {
                        Text("\(formatMMSS(vm.currentTime)) / \(formatMMSS(vm.totalDuration))")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.88))

                        Button { vm.seek(to: vm.project.trimStart) } label: {
                            Image(systemName: "backward.end.fill").font(.system(size: 13)).foregroundColor(.white)
                        }
                        .buttonStyle(.plain)

                        Button { vm.togglePlay() } label: {
                            Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                        .liquidGlassSurface(in: Circle(), interactive: true, tint: Color(hex: "#2563EB"))

                        Text("导出时长 \(formatMMSS(vm.project.effectiveDuration))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .liquidGlassSurface(in: Capsule(), interactive: true)
                }

                // Floating Inset Concentric Liquid Glass Timeline Dock
                StudioTimelineView(
                    project: $vm.project,
                    currentTime: $vm.currentTime,
                    selectedZoomID: $vm.selectedZoomID,
                    thumbnails: vm.timelineThumbnails,
                    totalDuration: vm.totalDuration,
                    onSeek: { vm.seek(to: $0) },
                    onAutoSmartZooms: { vm.applyAutoSmartZooms() },
                    onAddZoomAtPlayhead: { vm.addZoomAtPlayhead() },
                    onAddCutAtPlayhead: { vm.addCutAtPlayhead() }
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .navigationTitle(vm.project.title)
        .inspector(isPresented: $vm.showInspector) {
            inspectorContent
                .inspectorColumnWidth(min: 276, ideal: 296, max: 330)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    TextField("项目标题", text: $vm.project.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: 220)
                    Text("演播室")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Color(hex: "#60A5FA"))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color(hex: "#2563EB").opacity(0.22), in: Capsule())
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if let banner = vm.statusBanner {
                    Text(banner)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.secondary)
                }

                Button {
                    callbacks.onCloudUploadVideo(vm.project.videoURL, vm.project.title)
                    vm.statusBanner = "已生成局域网分享链接！"
                } label: {
                    Label("云端分享", systemImage: "icloud.and.arrow.up")
                }
                .help("上传至局域网分享")

                Button("导出") {
                    vm.showExportSheet = true
                }
                .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))

                Button {
                    withAnimation(.spring(duration: 0.25)) {
                        vm.showInspector.toggle()
                    }
                } label: {
                    Label("检查器", systemImage: "sidebar.trailing")
                }
                .help("显示/隐藏演播室检查器")
            }
        }
        .preferredColorScheme(.dark)
        .onDisappear { vm.stopPlayback() }
        .sheet(isPresented: $vm.showExportSheet) {
            exportSheetView
        }
    }

    // MARK: - Native Trailing Inspector

    private var inspectorContent: some View {
        VStack(spacing: 0) {
            // Compact Apple-style icon tab strip at top of inspector
            LiquidGlassContainer(spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(StudioInspectorTab.allCases) { tab in
                        let active = vm.activeTab == tab
                        Button {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { vm.activeTab = tab }
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: tab.symbol)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(tab.title)
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundColor(active ? .white : .secondary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(active ? Color(hex: "#2563EB") : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }

            Divider()

            if vm.activeTab == .background {
                BackgroundInspectorView(config: $vm.project.background, settingsStore: settingsStore)
                    .onChange(of: vm.project.background) { _, _ in vm.refreshPreviewFrame() }
            } else {
                Form {
                    switch vm.activeTab {
                    case .cursor: cursorSections
                    case .audio: audioSections
                    case .webcam: webcamSections
                    case .trim: trimSections
                    case .effects: effectsSections
                    case .background: EmptyView()
                    }
                }
                .id(vm.activeTab)
                .formStyle(.grouped)
                .liquidScrollEdgeSoft()
            }
        }
    }

    @ViewBuilder
    private var cursorSections: some View {
        Section("光标外观") {
            Toggle("显示光标", isOn: $vm.project.cursorAppearance.showCursor)
                .onChange(of: vm.project.cursorAppearance) { _, _ in vm.refreshPreviewFrame() }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("光标尺寸")
                    Spacer()
                    Text(String(format: "%.1fx", vm.project.cursorAppearance.scale))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Slider(value: $vm.project.cursorAppearance.scale, in: 1.0...3.0, step: 0.1)
                    .tint(Color(hex: "#2563EB"))
            }

            Picker("样式", selection: $vm.project.cursorAppearance.style) {
                ForEach(StudioCursorStyle.allCases) { s in Text(s.displayName).tag(s) }
            }
            .pickerStyle(.segmented)

            Picker("移动轨迹", selection: $vm.project.cursorAppearance.motion) {
                Text("自然").tag(StudioCursorMotion.natural)
                Text("平滑").tag(StudioCursorMotion.smooth)
            }
            .pickerStyle(.segmented)
        }

        Section("点击动画") {
            Toggle("按压缩放动画", isOn: $vm.project.cursorAppearance.pressEffect)
            Toggle("波纹扩散动画", isOn: $vm.project.cursorAppearance.rippleAnimation)
            ColorPicker("点击颜色", selection: Binding(
                get: { vm.project.cursorAppearance.clickColor.swiftUIColor },
                set: { vm.project.cursorAppearance.clickColor = CodableColor(nsColor: NSColor($0)) }
            ))
        }
    }

    @ViewBuilder
    private var audioSections: some View {
        Section("混音音量") {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("系统音频")
                    Spacer()
                    Text("\(Int(vm.project.systemAudioVolume * 100))%").font(.system(size: 11, design: .monospaced))
                }
                Slider(value: $vm.project.systemAudioVolume, in: 0...1.5).tint(Color(hex: "#2563EB"))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("麦克风")
                    Spacer()
                    Text("\(Int(vm.project.micVolume * 100))%").font(.system(size: 11, design: .monospaced))
                }
                Slider(value: $vm.project.micVolume, in: 0...1.5).tint(Color(hex: "#2563EB"))
            }
        }
    }

    @ViewBuilder
    private var webcamSections: some View {
        Section("摄像头叠加") {
            Toggle("显示摄像头画面", isOn: $vm.project.webcamOverlay.enabled)
            Picker("形状", selection: $vm.project.webcamOverlay.shape) {
                ForEach(WebcamShape.allCases) { s in Text(s.displayName).tag(s) }
            }
            Picker("位置", selection: $vm.project.webcamOverlay.position) {
                ForEach(WebcamPosition.allCases) { p in Text(p.displayName).tag(p) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("大小")
                    Spacer()
                    Text("\(Int(vm.project.webcamOverlay.sizeFraction * 100))%").font(.system(size: 11, design: .monospaced))
                }
                Slider(value: $vm.project.webcamOverlay.sizeFraction, in: 0.12...0.40).tint(Color(hex: "#2563EB"))
            }
            Toggle("镜像翻转画面", isOn: $vm.project.webcamOverlay.mirrored)
        }
    }

    @ViewBuilder
    private var trimSections: some View {
        Section("首尾裁剪") {
            VStack(alignment: .leading, spacing: 4) {
                Text("开始时间：\(String(format: "%.1fs", vm.project.trimStart))")
                Slider(value: $vm.project.trimStart, in: 0...max(0.1, vm.project.trimEnd - 0.2))
                    .tint(Color(hex: "#2563EB"))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("结束时间：\(String(format: "%.1fs", vm.project.trimEnd))")
                Slider(value: $vm.project.trimEnd, in: min(vm.totalDuration, vm.project.trimStart + 0.2)...vm.totalDuration)
                    .tint(Color(hex: "#2563EB"))
            }
        }

        Section("已剪除片段 (\(vm.project.cutSegments.count))") {
            if vm.project.cutSegments.isEmpty {
                Text("在下方时间轴点击“剪除 2 秒”即可跳过失误片段。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(vm.project.cutSegments) { cut in
                    HStack {
                        Text("\(String(format: "%.1fs", cut.startTime)) – \(String(format: "%.1fs", cut.endTime))")
                            .font(.system(size: 11.5, design: .monospaced))
                        Spacer()
                        Button("恢复") {
                            vm.project.cutSegments.removeAll(where: { $0.id == cut.id })
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var effectsSections: some View {
        Section("动态特效") {
            Toggle("动态模糊 (Motion Blur)", isOn: $vm.project.motionBlurEnabled)
            if vm.project.motionBlurEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("模糊强度：\(Int(vm.project.motionBlurIntensity * 100))%")
                    Slider(value: $vm.project.motionBlurIntensity, in: 0.1...1.0).tint(Color(hex: "#2563EB"))
                }
            }
        }

        Section("输出画幅") {
            Picker("画幅比例", selection: $vm.project.outputAspectRatio) {
                ForEach(AspectRatioPreset.allCases) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }
        }
    }

    // MARK: - Export Sheet

    private var exportSheetView: some View {
        VStack(spacing: 0) {
            Form {
                Section("导出演播室视频") {
                    Picker("导出格式", selection: $vm.exportFormat) {
                        ForEach(RecordingFormat.allCases) { f in Text(f.displayName).tag(f) }
                    }
                    Picker("平台画幅", selection: $vm.project.outputAspectRatio) {
                        Text("原始比例").tag(AspectRatioPreset.free)
                        Text("横屏 / B站 / YouTube (16:9)").tag(AspectRatioPreset.ratio16x9)
                        Text("方形 (1:1)").tag(AspectRatioPreset.ratio1x1)
                        Text("竖屏 / 抖音 / 小红书 (9:16)").tag(AspectRatioPreset.ratio9x16)
                    }
                    Picker("帧率", selection: $vm.exportFPS) {
                        Text("15 FPS").tag(15)
                        Text("24 FPS").tag(24)
                        Text("30 FPS").tag(30)
                        Text("60 FPS").tag(60)
                    }
                    Picker("画质", selection: $vm.exportQuality) {
                        ForEach(RecordingQuality.allCases) { q in Text(q.displayName).tag(q) }
                    }
                }

                if vm.isExporting {
                    Section("渲染进度") {
                        ProgressView(value: vm.exportProgress)
                        Text("硬件加速渲染中：\(Int(vm.exportProgress * 100))%")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("取消") { vm.showExportSheet = false }
                    .liquidGlassButton()
                    .disabled(vm.isExporting)
                Spacer()
                Button("导出并保存…") {
                    runExport()
                }
                .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
                .disabled(vm.isExporting)
            }
            .padding(16)
        }
        .frame(width: 440, height: 340)
    }

    private func runExport() {
        let savePanel = NSSavePanel()
        let ext = vm.exportFormat == .gif ? "gif" : "mp4"
        savePanel.nameFieldStringValue = settingsStore.settings.formattedFilename(prefix: vm.project.title, ext: ext)
        savePanel.allowedContentTypes = [vm.exportFormat == .gif ? .gif : .mpeg4Movie]
        guard savePanel.runModal() == .OK, let url = savePanel.url else { return }

        vm.stopPlayback()
        vm.isExporting = true
        vm.exportProgress = 0
        let projectSnapshot = vm.project
        let exportSettings = StudioExportSettings(
            format: vm.exportFormat,
            fps: vm.exportFPS,
            maxOutputWidth: vm.exportFormat == .gif ? settingsStore.settings.gifMaxWidth : 1920,
            quality: vm.exportQuality,
            aspectRatio: projectSnapshot.outputAspectRatio
        )

        Task {
            do {
                try await StudioVideoExporter.export(project: projectSnapshot, to: url, settings: exportSettings) { prog in
                    Task { @MainActor in vm.exportProgress = prog }
                }
                await MainActor.run {
                    vm.isExporting = false
                    vm.showExportSheet = false
                    vm.statusBanner = "已导出 \(url.lastPathComponent)"
                    callbacks.onExportCompleted(
                        url,
                        exportSettings.format,
                        projectSnapshot.telemetry.captureWidth,
                        projectSnapshot.telemetry.captureHeight,
                        projectSnapshot.effectiveDuration
                    )
                }
            } catch {
                await MainActor.run {
                    vm.isExporting = false
                    vm.statusBanner = "导出失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func formatMMSS(_ t: TimeInterval) -> String {
        let s = max(0, Int(round(t)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

import AppKit
import ChengYingCore
import SwiftUI
import UniformTypeIdentifiers

public struct AnnotationEditorCallbacks {
    public var onSaveCompleted: (CGImage, ChengYingProject?, UUID?) -> Void
    public var onPinImage: (CGImage, String) -> Void
    public var onOCRImage: (CGImage) -> Void
    public var onCloudUploadImage: (CGImage, String) -> Void
}

/// First-party macOS 26 / 27 Preview + Freeform inspired Annotation Editor:
/// - Hosted via `NSHostingController` (`toolbarStyle = .unified`) so SwiftUI `.toolbar` renders
///   authentic Apple Liquid Glass floating toolbar pill clusters beside the traffic lights.
/// - Native `.inspector(isPresented:)` hosts the Background / Wallpaper Studio on the trailing edge.
/// - Edge-to-edge full-bleed canvas with an Apple Freeform-style floating bottom Liquid Glass tool dock.
@MainActor
public final class AnnotationEditorWindowManager {
    private var openWindows: [UUID: NSWindow] = [:]
    private var closeObservers: [UUID: WindowCloseObserver] = [:]

    public init() {}

    public func openEditor(
        baseImage: CGImage,
        title: String,
        project: ChengYingProject? = nil,
        existingItemID: UUID? = nil,
        settingsStore: SettingsStore,
        callbacks: AnnotationEditorCallbacks
    ) {
        let model = AnnotationEditorModel(
            baseImage: baseImage,
            title: title,
            project: project,
            existingItemID: existingItemID,
            settings: settingsStore.settings
        )
        let windowID = UUID()

        let view = AnnotationEditorRootView(
            model: model,
            settingsStore: settingsStore,
            callbacks: callbacks,
            onClose: { [weak self] in
                self?.openWindows[windowID]?.close()
            }
        )

        let win = LiquidGlassHosting.makeNativeWindow(
            rootView: view,
            title: title,
            size: NSSize(width: 1220, height: 780),
            minSize: NSSize(width: 940, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            toolbarStyle: .unified
        )

        let observer = WindowCloseObserver { [weak self, weak model] in
            model?.clearMemory()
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

private final class AnnotationEditorUIState: ObservableObject {
    @Published var showColorPopover = false
    @Published var showTransformPopover = false
    @Published var resizeWText = ""
    @Published var resizeHText = ""
    @Published var statusToast: String?
}

private struct AnnotationEditorRootView: View {
    @ObservedObject var model: AnnotationEditorModel
    @ObservedObject var settingsStore: SettingsStore
    let callbacks: AnnotationEditorCallbacks
    let onClose: () -> Void

    @StateObject private var ui = AnnotationEditorUIState()

    var body: some View {
        ZStack {
            StudioCanvasBackdrop(isDark: false)
                .ignoresSafeArea()

            // Full-bleed interactive vector canvas
            AnnotationCanvasView(
                model: model,
                smoothPencil: settingsStore.settings.smoothPencilStrokes
            )

            // Top floating banners (Crop confirm / status toast)
            VStack {
                if model.activeTool == .crop {
                    cropConfirmBanner
                        .padding(.top, 14)
                }

                if let toast = ui.statusToast {
                    Text(toast)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .liquidGlassSurface(in: Capsule(), tint: Color(hex: "#2563EB"))
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                        .padding(.top, 14)
                }

                Spacer()

                // Apple Freeform-style Floating Bottom Liquid Glass Tool Palette + Zoom & Drag Me Pills
                floatingBottomWorkspaceBar
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
            }
        }
        .navigationTitle(model.title)
        .inspector(isPresented: $model.showBackgroundSidebar) {
            BackgroundInspectorView(config: $model.background, settingsStore: settingsStore)
                .inspectorColumnWidth(min: 262, ideal: 282, max: 320)
        }
        .toolbar {
            // Left cluster: Canvas transform & Undo/Redo
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    if model.activeTool == .crop {
                        model.activeTool = .select
                        model.pendingCropRect = nil
                    } else {
                        model.activeTool = .crop
                        model.pendingCropRect = CGRect(origin: .zero, size: model.canvasSize)
                    }
                } label: {
                    Label("裁剪", systemImage: "crop")
                }
                .help("裁剪图片 (C)")

                Button {
                    let s = model.canvasSize
                    ui.resizeWText = "\(Int(s.width))"
                    ui.resizeHText = "\(Int(s.height))"
                    ui.showTransformPopover.toggle()
                } label: {
                    Label("变换与拼图", systemImage: "arrow.up.left.and.arrow.down.right.rectangle")
                }
                .help("尺寸调整、旋转、翻转与拼图")
                .popover(isPresented: $ui.showTransformPopover, arrowEdge: .bottom) {
                    transformPopoverView
                }

                Button { model.undo() } label: {
                    Label("撤销", systemImage: "arrow.uturn.backward")
                }
                .disabled(!model.canUndo)
                .keyboardShortcut("z", modifiers: .command)

                Button { model.redo() } label: {
                    Label("重做", systemImage: "arrow.uturn.forward")
                }
                .disabled(!model.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }

            // Center cluster: Active tool styling (Color, Stroke, Contextual options)
            ToolbarItemGroup(placement: .principal) {
                Button {
                    ui.showColorPopover.toggle()
                } label: {
                    Circle()
                        .fill(model.activeColor.swiftUIColor)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Color.primary.opacity(0.28), lineWidth: 1.2))
                }
                .help("调色板与屏幕取色")
                .popover(isPresented: $ui.showColorPopover, arrowEdge: .bottom) {
                    colorPalettePopover
                }

                Menu {
                    ForEach([2.0, 4.0, 7.0, 11.0, 16.0], id: \.self) { w in
                        Button("\(Int(w)) px") {
                            model.strokeWidth = w
                            model.applySelectedPropertyChange { $0.strokeWidth = w }
                        }
                    }
                } label: {
                    Label("\(Int(model.strokeWidth)) px", systemImage: "lineweight")
                }
                .help("线条粗细")

                contextualToolbarControls
            }

            // Right cluster: Quick share/pin/copy + Save/Done + Native Trailing Background Inspector toggle
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    if let cg = model.renderComposite() {
                        ImageExporter.copyToPasteboard(image: cg)
                        SoundEffectPlayer.playCopy(enabled: settingsStore.settings.playSounds)
                        flashToast("已复制到剪贴板")
                    }
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .keyboardShortcut("c", modifiers: .command)
                .help("复制标注后的图片 (⌘C)")

                Button {
                    if let cg = model.renderComposite() {
                        callbacks.onPinImage(cg, model.title)
                    }
                } label: {
                    Label("置顶", systemImage: "pin")
                }
                .help("置顶贴图")

                Button {
                    if let cg = model.renderComposite() {
                        callbacks.onOCRImage(cg)
                        flashToast("已识别并复制文字")
                    }
                } label: {
                    Label("OCR", systemImage: "text.viewfinder")
                }
                .help("识别文字 (OCR)")

                Button {
                    if let cg = model.renderComposite() {
                        shareImage(cg)
                    }
                } label: {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                .help("系统分享")

                Button {
                    if let cg = model.renderComposite() {
                        callbacks.onCloudUploadImage(cg, model.title)
                        flashToast("正在上传至云端…")
                    }
                } label: {
                    Label("云端分享", systemImage: "icloud.and.arrow.up")
                }
                .help("上传至局域网分享")

                Button("另存为…") {
                    saveAsDialog()
                }
                .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Button("完成") {
                    commitAndClose()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button {
                    withAnimation(.spring(duration: 0.25)) {
                        model.showBackgroundSidebar.toggle()
                        if model.showBackgroundSidebar && !model.background.enabled {
                            model.background.enabled = true
                            if model.background.kind == .none {
                                model.background.kind = .gradient
                            }
                        }
                    }
                } label: {
                    Label("背景与壁纸", systemImage: "sidebar.trailing")
                }
                .help("显示/隐藏背景与壁纸检查器")
            }
        }
        .onKeyPress(.delete) {
            if model.editingTextLayerID == nil {
                model.deleteSelectedLayer()
                return .handled
            }
            return .ignored
        }
    }

    // MARK: - Apple Freeform-Style Floating Bottom Tool Dock

    private var floatingBottomWorkspaceBar: some View {
        LiquidGlassContainer(spacing: 12) {
            HStack(spacing: 12) {
                // Bottom-left compact Zoom & Dimensions glass pill
                HStack(spacing: 6) {
                    Button { model.zoomScale = max(0.25, model.zoomScale - 0.15) } label: {
                        Image(systemName: "minus").font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button("50%") { model.zoomScale = 0.5 }
                        Button("75%") { model.zoomScale = 0.75 }
                        Button("100%") { model.zoomScale = 1.0 }
                        Button("150%") { model.zoomScale = 1.5 }
                        Button("200%") { model.zoomScale = 2.0 }
                    } label: {
                        Text("\(Int(round(model.zoomScale * 100)))%")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .frame(width: 44)
                    }
                    .menuStyle(.borderlessButton)

                    Button { model.zoomScale = min(3.0, model.zoomScale + 0.15) } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)

                    Divider().frame(height: 14)

                    Text("\(Int(model.canvasSize.width))×\(Int(model.canvasSize.height))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .liquidGlassSurface(in: Capsule(), interactive: true)

                Spacer()

                // Center Apple Freeform-style Floating 13-Tool Palette
                HStack(spacing: 4) {
                    ForEach(AnnotationTool.centerToolbarTools) { tool in
                        let isActive = model.activeTool == tool
                        Button {
                            withAnimation(.spring(duration: 0.2)) {
                                model.activeTool = tool
                                if tool != .crop { model.pendingCropRect = nil }
                                if tool == .highlighter { model.loadOCRLinesIfNeeded() }
                            }
                        } label: {
                            Image(systemName: tool.symbolName)
                                .symbolRenderingMode(.hierarchical)
                                .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                                .foregroundColor(isActive ? .white : .primary)
                                .frame(width: 34, height: 34)
                                .background(isActive ? Color(hex: "#2563EB") : Color.clear, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("\(tool.displayName) (\(tool.shortcutKey))")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .liquidGlassSurface(in: Capsule(), interactive: true)
                .shadow(color: .black.opacity(0.16), radius: 18, y: 6)

                Spacer()

                // Bottom-right "Drag Me" Glass Pill
                EditorDragMePill(renderImage: { model.renderComposite() }, title: model.title)
                    .frame(width: 112, height: 34)
                    .liquidGlassSurface(in: Capsule(), interactive: true)
            }
        }
    }

    // MARK: - Contextual Toolbar Controls

    @ViewBuilder
    private var contextualToolbarControls: some View {
        switch model.activeTool {
        case .arrow:
            Menu {
                ForEach(ArrowStyle.allCases) { style in
                    Button(style.displayName) {
                        model.arrowStyle = style
                        model.applySelectedPropertyChange { $0.arrowStyle = style }
                    }
                }
            } label: {
                Text(model.arrowStyle.displayName)
            }

        case .text:
            Menu {
                ForEach([16, 20, 24, 30, 36, 48, 64], id: \.self) { sz in
                    Button("\(sz) pt") {
                        model.fontSize = CGFloat(sz)
                        model.applySelectedPropertyChange { $0.fontSize = CGFloat(sz) }
                    }
                }
            } label: {
                Text("\(Int(model.fontSize)) pt")
            }

            Menu {
                ForEach(TextAnnotationStyle.allCases) { st in
                    Button(st.displayName) {
                        model.textStyle = st
                        model.applySelectedPropertyChange { $0.textStyle = st }
                    }
                }
            } label: {
                Text(model.textStyle.displayName)
            }

        case .pixelate:
            Toggle("随机防还原", isOn: $model.randomizePixelate)
                .toggleStyle(.checkbox)

        case .blur:
            Picker("模糊模式", selection: $model.blurMode) {
                Text("平滑").tag(BlurMode.smooth)
                Text("安全").tag(BlurMode.secure)
            }
            .pickerStyle(.segmented)
            .frame(width: 112)

        case .counter:
            Button("#\(model.nextCounterNumber) 重置") {
                model.nextCounterNumber = 1
            }

        default:
            EmptyView()
        }
    }

    // MARK: - Popovers & Crop Banner

    private var colorPalettePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("调色板").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    let sampler = NSColorSampler()
                    sampler.show { picked in
                        if let picked {
                            let codable = CodableColor(nsColor: picked)
                            Task { @MainActor in
                                model.activeColor = codable
                                model.applySelectedPropertyChange { $0.color = codable }
                                settingsStore.addFavoriteColor(codable)
                            }
                        }
                    }
                } label: {
                    Label("屏幕取色", systemImage: "eyedropper")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .controlSize(.small)
                .liquidGlassButton()
            }

            let cols = Array(repeating: GridItem(.fixed(24), spacing: 8), count: 7)
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(settingsStore.settings.favoriteColors, id: \.self) { color in
                    Button {
                        model.activeColor = color
                        model.applySelectedPropertyChange { $0.color = color }
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .stroke(model.activeColor == color ? Color(hex: "#2563EB") : Color.primary.opacity(0.2), lineWidth: model.activeColor == color ? 2.5 : 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack {
                ColorPicker("自定义颜色", selection: Binding(
                    get: { model.activeColor.swiftUIColor },
                    set: { newColor in
                        let codable = CodableColor(nsColor: NSColor(newColor))
                        model.activeColor = codable
                        model.applySelectedPropertyChange { $0.color = codable }
                    }
                ))
                .font(.system(size: 12))

                Spacer()

                Button("+ 收藏") {
                    settingsStore.addFavoriteColor(model.activeColor)
                }
                .controlSize(.small)
                .liquidGlassButton()
            }
        }
        .padding(14)
        .frame(width: 256)
    }

    private var transformPopoverView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("变换与拼图").font(.system(size: 13, weight: .bold))

            HStack(spacing: 8) {
                Button {
                    model.pushUndoSnapshot()
                    model.transform.rotation90Steps = (model.transform.rotation90Steps + 3) % 4
                } label: { Label("向左旋转", systemImage: "rotate.left").frame(maxWidth: .infinity) }
                .liquidGlassButton()

                Button {
                    model.pushUndoSnapshot()
                    model.transform.rotation90Steps = (model.transform.rotation90Steps + 1) % 4
                } label: { Label("向右旋转", systemImage: "rotate.right").frame(maxWidth: .infinity) }
                .liquidGlassButton()
            }

            HStack(spacing: 8) {
                Button {
                    model.pushUndoSnapshot()
                    model.transform.flipHorizontal.toggle()
                } label: { Label("水平翻转", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right").frame(maxWidth: .infinity) }
                .liquidGlassButton()

                Button {
                    model.pushUndoSnapshot()
                    model.transform.flipVertical.toggle()
                } label: { Label("垂直翻转", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down").frame(maxWidth: .infinity) }
                .liquidGlassButton()
            }

            Divider()

            Text("调整画布尺寸").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 6) {
                TextField("宽", text: $ui.resizeWText).textFieldStyle(.roundedBorder).frame(width: 72)
                Text("×")
                TextField("高", text: $ui.resizeHText).textFieldStyle(.roundedBorder).frame(width: 72)
                Button("应用") {
                    if let w = Int(ui.resizeWText), let h = Int(ui.resizeHText), w >= 16, h >= 16 {
                        model.pushUndoSnapshot()
                        model.transform.resizeWidth = w
                        model.transform.resizeHeight = h
                        ui.showTransformPopover = false
                    }
                }
                .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
            }

            Divider()

            Button {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
                panel.allowsMultipleSelection = true
                if panel.runModal() == .OK {
                    for url in panel.urls {
                        model.addCombinedImage(from: url)
                    }
                    ui.showTransformPopover = false
                }
            } label: {
                Label("添加 / 拼接其他图片…", systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .liquidGlassButton()
        }
        .padding(14)
        .frame(width: 276)
    }

    private var cropConfirmBanner: some View {
        LiquidGlassContainer(spacing: 8) {
            HStack(spacing: 10) {
                Picker("比例", selection: $model.cropAspectRatio) {
                    ForEach(AspectRatioPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 82)

                Button("应用裁剪") {
                    if let rect = model.pendingCropRect, rect.width >= 10, rect.height >= 10 {
                        model.pushUndoSnapshot()
                        model.cropRect = rect
                    }
                    model.pendingCropRect = nil
                    model.activeTool = .select
                }
                .controlSize(.small)
                .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))

                Button("取消") {
                    model.pendingCropRect = nil
                    model.activeTool = .select
                }
                .controlSize(.small)
                .liquidGlassButton()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .liquidGlassSurface(in: Capsule(), interactive: true)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        }
    }

    // MARK: - Save & Share Actions

    private func saveAsDialog() {
        guard let cg = model.renderComposite() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = settingsStore.settings.formattedFilename(ext: settingsStore.settings.imageFormat.fileExtension)
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .pdf, UTType(filenameExtension: ChengYingProject.fileExtension) ?? .data]
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK, let url = panel.url {
            let ext = url.pathExtension.lowercased()
            do {
                if ext == ChengYingProject.fileExtension, let proj = model.makeChengYingProject() {
                    try ImageExporter.saveProject(proj, to: url)
                } else if ext == "pdf" {
                    try ImageExporter.exportPDF(image: cg, to: url)
                } else if ext == "jpg" || ext == "jpeg" {
                    try ImageExporter.write(image: cg, to: url, format: .jpeg, quality: settingsStore.settings.jpegQuality)
                } else if ext == "tiff" || ext == "tif" {
                    try ImageExporter.write(image: cg, to: url, format: .tiff)
                } else if ext == "heic" {
                    try ImageExporter.write(image: cg, to: url, format: .heic, quality: settingsStore.settings.jpegQuality)
                } else {
                    try ImageExporter.write(image: cg, to: url, format: .png)
                }
                flashToast("已保存 \(url.lastPathComponent)")
            } catch {
                flashToast("保存失败：\(error.localizedDescription)")
            }
        }
    }

    private func commitAndClose() {
        if let cg = model.renderComposite() {
            let proj = settingsStore.settings.autoSaveChengYingProjects ? model.makeChengYingProject() : nil
            callbacks.onSaveCompleted(cg, proj, model.existingItemID)
        }
        onClose()
    }

    private func shareImage(_ cg: CGImage) {
        let nsImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        let picker = NSSharingServicePicker(items: [nsImage])
        if let view = NSApp.keyWindow?.contentView {
            picker.show(relativeTo: NSRect(x: view.bounds.maxX - 180, y: view.bounds.maxY - 40, width: 10, height: 10), of: view, preferredEdge: .minY)
        }
    }

    private func flashToast(_ text: String) {
        ui.statusToast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if ui.statusToast == text { ui.statusToast = nil }
        }
    }
}

// MARK: - Genuine "Drag Me" Pill (NSDraggingSource)

private final class EditorDragMeNSView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var renderImage: (() -> CGImage?)?
    var title: String = "澄影标注"
    private var cachedCG: CGImage?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let text = "⠿ 拖走图片"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: (bounds.width - size.width) * 0.5, y: (bounds.height - size.height) * 0.5), withAttributes: attrs)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let cg = renderImage?() else { return }
        cachedCG = cg
        let provider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
        let dragItem = NSDraggingItem(pasteboardWriter: provider)
        let nsImg = NSImage(cgImage: cg, size: NSSize(width: min(180, cg.width), height: min(120, cg.height)))
        dragItem.setDraggingFrame(NSRect(x: 0, y: 0, width: nsImg.size.width, height: nsImg.size.height), contents: nsImg)
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        cachedCG = nil
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        return "\(safe).png"
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        defer { cachedCG = nil }
        guard let cg = cachedCG else {
            completionHandler(ImageExporterError.encodingFailed)
            return
        }
        do {
            try ImageExporter.write(image: cg, to: url, format: .png)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

private struct EditorDragMePill: NSViewRepresentable {
    let renderImage: () -> CGImage?
    let title: String

    func makeNSView(context: Context) -> EditorDragMeNSView {
        let v = EditorDragMeNSView()
        v.renderImage = renderImage
        v.title = title
        return v
    }

    func updateNSView(_ nsView: EditorDragMeNSView, context: Context) {
        nsView.renderImage = renderImage
        nsView.title = title
    }
}

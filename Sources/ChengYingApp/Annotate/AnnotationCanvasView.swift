import AppKit
import ChengYingCore
import Combine
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AnnotationEditorModel: ObservableObject {
    @Published var baseImage: CGImage
    @Published var layers: [AnnotationLayer] = []
    @Published var selectedLayerID: UUID?
    @Published var activeTool: AnnotationTool = .arrow
    @Published var activeColor: CodableColor
    @Published var strokeWidth: CGFloat
    @Published var arrowStyle: ArrowStyle
    @Published var textStyle: TextAnnotationStyle
    @Published var fontSize: CGFloat
    @Published var blurMode: BlurMode
    @Published var randomizePixelate: Bool
    @Published var redactionIntensity: Double = 0.65
    @Published var nextCounterNumber: Int = 1
    @Published var counterHasPointer: Bool = false
    @Published var spotlightOpacity: Double = 0.65

    @Published var cropRect: CGRect?
    @Published var pendingCropRect: CGRect?
    @Published var cropAspectRatio: AspectRatioPreset = .free
    @Published var transform: ImageTransform = ImageTransform()
    @Published var background: BackgroundConfiguration
    @Published var showBackgroundSidebar: Bool = false
    @Published var zoomScale: CGFloat = 1.0
    @Published var editingTextLayerID: UUID?

    @Published var ocrLines: [OCRTextLine] = []
    private var hasLoadedOCRLines = false
    private let smartHighlighterEnabled: Bool
    private let ocrLanguages: [String]

    var title: String
    var projectID: UUID
    var existingItemID: UUID?

    private struct Snapshot {
        let layers: [AnnotationLayer]
        let cropRect: CGRect?
        let transform: ImageTransform
        let background: BackgroundConfiguration
    }
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    init(
        baseImage: CGImage,
        title: String,
        project: ChengYingProject? = nil,
        existingItemID: UUID? = nil,
        settings: AppSettings
    ) {
        self.baseImage = baseImage
        self.title = project?.title ?? title
        self.projectID = project?.id ?? UUID()
        self.existingItemID = existingItemID
        self.layers = project?.layers ?? []
        self.cropRect = project?.cropRect
        self.transform = project?.transform ?? ImageTransform()
        self.background = project?.background ?? settings.defaultBackground
        self.activeColor = settings.defaultAnnotationColor
        self.strokeWidth = settings.defaultStrokeWidth
        self.arrowStyle = settings.defaultArrowStyle
        self.textStyle = settings.defaultTextStyle
        self.fontSize = settings.defaultFontSize
        self.blurMode = settings.defaultBlurMode
        self.randomizePixelate = settings.randomizePixelate

        self.smartHighlighterEnabled = settings.smartHighlighterTextDetection
        self.ocrLanguages = settings.ocrLanguages

        if let maxCounter = layers.filter({ $0.kind == .counter }).map(\.counterNumber).max() {
            self.nextCounterNumber = maxCounter + 1
        }
    }

    /// Lazy on-demand OCR line detection: ONLY runs if the user actually selects the Highlighter tool,
    /// using the isolated `--ocr-worker` subprocess so Vision weights never stay in main process RAM.
    func loadOCRLinesIfNeeded() {
        guard smartHighlighterEnabled, !hasLoadedOCRLines else { return }
        hasLoadedOCRLines = true
        let img = baseImage
        let langs = ocrLanguages
        let exeURL = Bundle.main.executableURL
        Task {
            if let ocr = try? await OCREngine.recognizeIsolated(in: img, workerExecutableURL: exeURL, languages: langs) {
                await MainActor.run { [weak self] in
                    self?.ocrLines = ocr.lines
                }
            }
        }
    }

    func clearMemory() {
        undoStack.removeAll(keepingCapacity: false)
        redoStack.removeAll(keepingCapacity: false)
        ocrLines.removeAll(keepingCapacity: false)
        layers.removeAll(keepingCapacity: false)
        RenderMemoryPool.purgeCaches()
    }

    var workingImage: CGImage {
        AnnotationRenderer.applyCropAndTransform(to: baseImage, cropRect: cropRect, transform: transform) ?? baseImage
    }

    var canvasSize: CGSize {
        let img = workingImage
        return CGSize(width: img.width, height: img.height)
    }

    func pushUndoSnapshot() {
        undoStack.append(Snapshot(layers: layers, cropRect: cropRect, transform: transform, background: background))
        if undoStack.count > 25 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(Snapshot(layers: layers, cropRect: cropRect, transform: transform, background: background))
        layers = prev.layers
        cropRect = prev.cropRect
        transform = prev.transform
        background = prev.background
        selectedLayerID = nil
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(Snapshot(layers: layers, cropRect: cropRect, transform: transform, background: background))
        layers = next.layers
        cropRect = next.cropRect
        transform = next.transform
        background = next.background
        selectedLayerID = nil
    }

    func deleteSelectedLayer() {
        guard let id = selectedLayerID else { return }
        pushUndoSnapshot()
        layers.removeAll(where: { $0.id == id })
        selectedLayerID = nil
        editingTextLayerID = nil
    }

    func duplicateSelectedLayer() {
        guard let id = selectedLayerID, var copy = layers.first(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        copy.id = UUID()
        copy.translate(dx: 24, dy: 24)
        layers.append(copy)
        selectedLayerID = copy.id
    }

    func addCombinedImage(from url: URL) {
        guard let cg = ImageExporter.loadCGImage(from: url),
              let png = ImageExporter.pngData(from: cg) else { return }
        pushUndoSnapshot()
        let size = canvasSize
        let maxW = size.width * 0.55
        let scale = min(1.0, maxW / max(CGFloat(cg.width), 1))
        let w = CGFloat(cg.width) * scale
        let h = CGFloat(cg.height) * scale
        let layer = AnnotationLayer(
            kind: .image,
            rect: CGRect(x: (size.width - w) * 0.5, y: (size.height - h) * 0.5, width: w, height: h),
            cornerRadius: 8,
            embeddedImagePNGData: png
        )
        layers.append(layer)
        selectedLayerID = layer.id
        activeTool = .select
    }

    func renderComposite(includeBackground: Bool = true) -> CGImage? {
        AnnotationRenderer.render(
            baseImage: baseImage,
            cropRect: cropRect,
            transform: transform,
            layers: layers,
            background: includeBackground ? background : BackgroundConfiguration()
        )
    }

    func makeChengYingProject() -> ChengYingProject? {
        guard let png = ImageExporter.pngData(from: baseImage) else { return nil }
        return ChengYingProject(
            id: projectID,
            title: title,
            baseImagePNGData: png,
            cropRect: cropRect,
            transform: transform,
            background: background,
            layers: layers
        )
    }

    func applySelectedPropertyChange(_ mutate: (inout AnnotationLayer) -> Void) {
        guard let id = selectedLayerID, let idx = layers.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        mutate(&layers[idx])
    }
}

/// Interactive high-DPI annotation canvas supporting all 13 tools, selection handles,
/// curved arrow quadratic Bezier control point dragging, inline text editing,
/// interactive crop box, Smart Highlighter text-line snapping, and drag-and-drop image combining.
private enum CanvasDragHandle {
    case move
    case arrowStart
    case arrowEnd
    case arrowControl
    case topLeft, topRight, bottomLeft, bottomRight
}

private final class CanvasGestureState: ObservableObject {
    @Published var draftLayer: AnnotationLayer?
    var dragStartCanvasPoint: CGPoint?
    var draggingLayerOriginal: AnnotationLayer?
    var activeDragHandle: CanvasDragHandle?
    @Published var isDropTargeted = false
}

struct AnnotationCanvasView: View {
    @ObservedObject var model: AnnotationEditorModel
    let smoothPencil: Bool

    @StateObject private var gestureState = CanvasGestureState()

    var body: some View {
        let previewCG = renderCanvasPreview()
        let imgSize = previewCG.map { CGSize(width: $0.width, height: $0.height) } ?? model.canvasSize
        let contentOffset = backgroundContentOrigin(fullSize: imgSize)

        ScrollView([.horizontal, .vertical]) {
            ZStack {
                Color.clear
                    .frame(
                        width: max(imgSize.width * model.zoomScale + 120, 760),
                        height: max(imgSize.height * model.zoomScale + 120, 520)
                    )

                ZStack(alignment: .topLeading) {
                    if let cg = previewCG {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: imgSize.width * model.zoomScale, height: imgSize.height * model.zoomScale)
                            .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
                    }

                    // Selection handles & inline text editor overlay (aligned to un-padded screenshot coordinates)
                    ZStack(alignment: .topLeading) {
                        if let selID = model.selectedLayerID,
                           let layer = model.layers.first(where: { $0.id == selID }),
                           model.activeTool != .crop {
                            selectionHandles(for: layer)
                        }

                        // Inline text editor when double-clicking or creating a text layer
                        if let editID = model.editingTextLayerID,
                           let idx = model.layers.firstIndex(where: { $0.id == editID }) {
                            let layer = model.layers[idx]
                            TextField("输入标注文字...", text: $model.layers[idx].text, onCommit: {
                                model.editingTextLayerID = nil
                            })
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: max(13, min(layer.fontSize * model.zoomScale * 0.7, 26)), weight: .semibold))
                            .frame(width: max(160, layer.rect.width * model.zoomScale))
                            .position(
                                x: (layer.rect.midX) * model.zoomScale,
                                y: (layer.rect.midY) * model.zoomScale
                            )
                        }

                        // Interactive Crop Overlay
                        if model.activeTool == .crop, let crop = model.pendingCropRect {
                            cropOverlay(rect: crop)
                        }
                    }
                    .offset(x: contentOffset.x * model.zoomScale, y: contentOffset.y * model.zoomScale)
                }
                .contentShape(Rectangle())
                .gesture(canvasDragGesture(contentOffset: contentOffset))
                .onTapGesture(count: 2) {
                    if let selID = model.selectedLayerID,
                       let layer = model.layers.first(where: { $0.id == selID }),
                       layer.kind == .text {
                        model.editingTextLayerID = selID
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color(hex: "#2563EB"), style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                        .opacity(gestureState.isDropTargeted ? 1 : 0)
                )
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $gestureState.isDropTargeted) { providers in
            handleImageDrop(providers: providers)
        }
    }

    private func renderCanvasPreview() -> CGImage? {
        var allLayers = model.layers
        if let draft = gestureState.draftLayer {
            allLayers.append(draft)
        }
        return AnnotationRenderer.render(
            baseImage: model.baseImage,
            cropRect: model.cropRect,
            transform: model.transform,
            layers: allLayers,
            background: model.background
        )
    }

    /// Computes where the screenshot sits inside the padded background canvas so pointer gestures map accurately.
    private func backgroundContentOrigin(fullSize: CGSize) -> CGPoint {
        guard model.background.enabled && model.background.kind != .none else { return .zero }
        let inner = model.canvasSize
        let pad = model.background.padding
        let availW = max(0, fullSize.width - pad * 2 - inner.width)
        let availH = max(0, fullSize.height - pad * 2 - inner.height)
        let x = pad + availW * model.background.alignment.horizontalFactor
        let y = pad + availH * model.background.alignment.verticalFactor
        return CGPoint(x: x, y: y)
    }

    // MARK: - Pointer Interaction

    private func canvasDragGesture(contentOffset: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let pt = CGPoint(
                    x: value.location.x / model.zoomScale - contentOffset.x,
                    y: value.location.y / model.zoomScale - contentOffset.y
                )
                let startPt = CGPoint(
                    x: value.startLocation.x / model.zoomScale - contentOffset.x,
                    y: value.startLocation.y / model.zoomScale - contentOffset.y
                )

                if model.activeTool == .crop {
                    var rect = CGRect(x: startPt.x, y: startPt.y, width: pt.x - startPt.x, height: pt.y - startPt.y).standardized
                    if let ratio = model.cropAspectRatio.ratio, rect.width > 4 {
                        rect.size.height = rect.width / ratio
                    }
                    let bounds = CGRect(origin: .zero, size: model.canvasSize)
                    model.pendingCropRect = rect.intersection(bounds)
                    return
                }

                if model.activeTool == .select {
                    handleSelectDrag(start: startPt, current: pt)
                    return
                }

                // Drawing new annotation layer
                if gestureState.dragStartCanvasPoint == nil {
                    gestureState.dragStartCanvasPoint = startPt
                    model.editingTextLayerID = nil
                    gestureState.draftLayer = createDraftLayer(start: startPt)
                }
                updateDraftLayer(start: gestureState.dragStartCanvasPoint ?? startPt, current: pt)
            }
            .onEnded { value in
                let pt = CGPoint(
                    x: value.location.x / model.zoomScale - contentOffset.x,
                    y: value.location.y / model.zoomScale - contentOffset.y
                )

                defer {
                    gestureState.dragStartCanvasPoint = nil
                    gestureState.draggingLayerOriginal = nil
                    gestureState.activeDragHandle = nil
                }

                if model.activeTool == .crop || model.activeTool == .select {
                    return
                }

                guard var finished = gestureState.draftLayer else { return }
                gestureState.draftLayer = nil

                // For single-click tools (Counter, Text), finalize nicely even on zero-distance tap
                if finished.kind == .counter {
                    let radius: CGFloat = 22
                    finished.rect = CGRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2)
                    model.pushUndoSnapshot()
                    model.layers.append(finished)
                    model.selectedLayerID = finished.id
                    model.nextCounterNumber += 1
                    return
                }

                if finished.kind == .text {
                    if finished.rect.width < 40 {
                        finished.rect = CGRect(x: pt.x - 10, y: pt.y - 20, width: 180, height: 48)
                    }
                    model.pushUndoSnapshot()
                    model.layers.append(finished)
                    model.selectedLayerID = finished.id
                    model.editingTextLayerID = finished.id
                    return
                }

                // Ignore accidental 1px drags for shape tools
                if finished.boundingBox.width < 4 && finished.boundingBox.height < 4 && finished.points.count < 2 {
                    return
                }

                model.pushUndoSnapshot()
                model.layers.append(finished)
                model.selectedLayerID = finished.id
            }
    }

    private func handleSelectDrag(start: CGPoint, current: CGPoint) {
        if gestureState.draggingLayerOriginal == nil {
            // Check handles on currently selected layer first
            if let selID = model.selectedLayerID, let layer = model.layers.first(where: { $0.id == selID }) {
                if let handle = hitTestHandle(at: start, for: layer) {
                    model.pushUndoSnapshot()
                    gestureState.draggingLayerOriginal = layer
                    gestureState.activeDragHandle = handle
                }
            }

            if gestureState.draggingLayerOriginal == nil {
                // Hit-test topmost layer under cursor
                if let hit = model.layers.reversed().first(where: { $0.boundingBox.insetBy(dx: -8, dy: -8).contains(start) }) {
                    model.selectedLayerID = hit.id
                    model.pushUndoSnapshot()
                    gestureState.draggingLayerOriginal = hit
                    gestureState.activeDragHandle = .move
                } else {
                    model.selectedLayerID = nil
                    model.editingTextLayerID = nil
                    return
                }
            }
        }

        guard let original = gestureState.draggingLayerOriginal,
              let idx = model.layers.firstIndex(where: { $0.id == original.id }),
              let handle = gestureState.activeDragHandle else { return }

        let dx = current.x - start.x
        let dy = current.y - start.y
        var updated = original

        switch handle {
        case .move:
            updated.translate(dx: dx, dy: dy)
        case .arrowStart:
            updated.startPoint = current
        case .arrowEnd:
            updated.endPoint = current
        case .arrowControl:
            updated.controlPoint = current
        case .topLeft:
            updated.rect = CGRect(x: current.x, y: current.y, width: original.rect.maxX - current.x, height: original.rect.maxY - current.y).standardized
        case .topRight:
            updated.rect = CGRect(x: original.rect.minX, y: current.y, width: current.x - original.rect.minX, height: original.rect.maxY - current.y).standardized
        case .bottomLeft:
            updated.rect = CGRect(x: current.x, y: original.rect.minY, width: original.rect.maxX - current.x, height: current.y - original.rect.minY).standardized
        case .bottomRight:
            updated.rect = CGRect(x: original.rect.minX, y: original.rect.minY, width: current.x - original.rect.minX, height: current.y - original.rect.minY).standardized
        }

        model.layers[idx] = updated
    }

    private func createDraftLayer(start: CGPoint) -> AnnotationLayer? {
        let kind: AnnotationLayerKind
        switch model.activeTool {
        case .rectangle: kind = .rectangle
        case .filledRectangle: kind = .filledRectangle
        case .ellipse: kind = .ellipse
        case .line: kind = .line
        case .arrow: kind = .arrow
        case .text: kind = .text
        case .pixelate: kind = .pixelate
        case .blur: kind = .blur
        case .spotlight: kind = .spotlight
        case .counter: kind = .counter
        case .highlighter: kind = .highlighter
        case .pencil: kind = .pencil
        case .select, .crop: return nil
        }

        var stroke = model.strokeWidth
        var startPoint = start
        if kind == .highlighter {
            // Smart text size detection via Vision OCR lines!
            if let matchedLine = OCREngine.matchingTextLine(at: start, in: model.ocrLines) {
                stroke = max(14, matchedLine.pixelRect.height * 1.15)
                startPoint = CGPoint(x: start.x, y: matchedLine.pixelRect.midY)
            } else {
                stroke = max(20, model.strokeWidth * 4.5)
            }
        }

        return AnnotationLayer(
            kind: kind,
            rect: CGRect(origin: startPoint, size: .zero),
            startPoint: startPoint,
            endPoint: startPoint,
            controlPoint: nil,
            points: [startPoint],
            color: kind == .highlighter ? (model.activeColor == .red ? .yellow : model.activeColor) : model.activeColor,
            strokeWidth: stroke,
            cornerRadius: kind == .spotlight ? 10 : 8,
            opacity: kind == .spotlight ? model.spotlightOpacity : 1.0,
            arrowStyle: model.arrowStyle,
            text: "标注文字",
            fontSize: model.fontSize,
            textStyle: model.textStyle,
            blurMode: model.blurMode,
            redactionIntensity: model.redactionIntensity,
            randomizePixelate: model.randomizePixelate,
            randomSeed: UInt64.random(in: 1...UInt64.max),
            counterNumber: model.nextCounterNumber,
            counterHasPointer: model.counterHasPointer,
            smoothFreehand: smoothPencil
        )
    }

    private func updateDraftLayer(start: CGPoint, current: CGPoint) {
        guard var draft = gestureState.draftLayer else { return }
        switch draft.kind {
        case .line, .arrow:
            draft.startPoint = start
            draft.endPoint = current
            if draft.kind == .arrow && draft.arrowStyle == .curved {
                draft.controlPoint = CGPoint(
                    x: (start.x + current.x) * 0.5 - (current.y - start.y) * 0.25,
                    y: (start.y + current.y) * 0.5 + (current.x - start.x) * 0.25
                )
            }
        case .pencil:
            if let last = draft.points.last, hypot(current.x - last.x, current.y - last.y) >= 3 {
                draft.points.append(current)
            }
        case .highlighter:
            // Snap horizontally when highlighting a detected OCR text line
            let y = OCREngine.matchingTextLine(at: start, in: model.ocrLines)?.pixelRect.midY ?? start.y
            let snapped = CGPoint(x: current.x, y: abs(current.y - y) < 28 ? y : current.y)
            if draft.points.count >= 2 && abs(snapped.y - draft.points[0].y) < 12 {
                draft.points = [draft.points[0], CGPoint(x: snapped.x, y: draft.points[0].y)]
            } else {
                draft.points.append(snapped)
            }
        case .counter:
            let radius: CGFloat = 22
            draft.rect = CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)
            draft.endPoint = current
            draft.counterHasPointer = hypot(current.x - start.x, current.y - start.y) > 28
        default:
            draft.rect = CGRect(x: start.x, y: start.y, width: current.x - start.x, height: current.y - start.y).standardized
        }
        gestureState.draftLayer = draft
    }

    // MARK: - Selection & Crop Overlays

    private func hitTestHandle(at pt: CGPoint, for layer: AnnotationLayer) -> CanvasDragHandle? {
        let thresh: CGFloat = 14 / max(model.zoomScale, 0.3)
        if layer.kind == .arrow || layer.kind == .line {
            if hypot(pt.x - layer.startPoint.x, pt.y - layer.startPoint.y) <= thresh { return .arrowStart }
            if hypot(pt.x - layer.endPoint.x, pt.y - layer.endPoint.y) <= thresh { return .arrowEnd }
            if let cp = layer.controlPoint, hypot(pt.x - cp.x, pt.y - cp.y) <= thresh { return .arrowControl }
            return nil
        }
        let r = layer.rect.standardized
        if hypot(pt.x - r.minX, pt.y - r.minY) <= thresh { return .topLeft }
        if hypot(pt.x - r.maxX, pt.y - r.minY) <= thresh { return .topRight }
        if hypot(pt.x - r.minX, pt.y - r.maxY) <= thresh { return .bottomLeft }
        if hypot(pt.x - r.maxX, pt.y - r.maxY) <= thresh { return .bottomRight }
        return nil
    }

    @ViewBuilder
    private func selectionHandles(for layer: AnnotationLayer) -> some View {
        let z = model.zoomScale
        if layer.kind == .arrow || layer.kind == .line {
            ZStack {
                handleDot(at: CGPoint(x: layer.startPoint.x * z, y: layer.startPoint.y * z), color: Color(hex: "#2563EB"))
                handleDot(at: CGPoint(x: layer.endPoint.x * z, y: layer.endPoint.y * z), color: Color(hex: "#2563EB"))
                if let cp = layer.controlPoint {
                    handleDot(at: CGPoint(x: cp.x * z, y: cp.y * z), color: .orange)
                }
            }
            .allowsHitTesting(false)
        } else {
            let r = layer.boundingBox
            let scaled = CGRect(x: r.minX * z, y: r.minY * z, width: r.width * z, height: r.height * z)
            ZStack {
                Rectangle()
                    .stroke(Color(hex: "#2563EB"), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: scaled.width, height: scaled.height)
                    .position(x: scaled.midX, y: scaled.midY)
                handleDot(at: CGPoint(x: scaled.minX, y: scaled.minY), color: Color(hex: "#2563EB"))
                handleDot(at: CGPoint(x: scaled.maxX, y: scaled.minY), color: Color(hex: "#2563EB"))
                handleDot(at: CGPoint(x: scaled.minX, y: scaled.maxY), color: Color(hex: "#2563EB"))
                handleDot(at: CGPoint(x: scaled.maxX, y: scaled.maxY), color: Color(hex: "#2563EB"))
            }
            .allowsHitTesting(false)
        }
    }

    private func handleDot(at point: CGPoint, color: Color) -> some View {
        Circle()
            .fill(Color.white)
            .frame(width: 10, height: 10)
            .overlay(Circle().stroke(color, lineWidth: 2))
            .shadow(color: .black.opacity(0.35), radius: 2)
            .position(point)
    }

    private func cropOverlay(rect: CGRect) -> some View {
        let z = model.zoomScale
        let scaled = CGRect(x: rect.minX * z, y: rect.minY * z, width: rect.width * z, height: rect.height * z)
        return Rectangle()
            .stroke(Color.white, lineWidth: 2)
            .background(Rectangle().stroke(Color(hex: "#2563EB"), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .frame(width: max(2, scaled.width), height: max(2, scaled.height))
            .position(x: scaled.midX, y: scaled.midY)
            .allowsHitTesting(false)
    }

    private func handleImageDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        Task { @MainActor in
                            model.addCombinedImage(from: url)
                        }
                    }
                }
            }
        }
        return accepted
    }
}

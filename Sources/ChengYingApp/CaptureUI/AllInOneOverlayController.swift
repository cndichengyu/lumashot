import AppKit
import ChengYingCore
import Combine
import CoreGraphics
import SwiftUI

public enum OverlaySelectionResult {
    case directCopy(image: CGImage, appKitRect: CGRect, displayID: UInt32)
    case directPin(image: CGImage, appKitRect: CGRect, displayID: UInt32)
    case directSave(image: CGImage, appKitRect: CGRect, displayID: UInt32)
    case directAnnotate(baseImage: CGImage, layers: [AnnotationLayer], appKitRect: CGRect, displayID: UInt32)
    case directOCR(image: CGImage)
    case colorPicked(text: String)
    case area(appKitRect: CGRect, displayID: UInt32, frozenImage: CGImage?, mode: CaptureMode)
    case fullscreen(displayID: UInt32)
    case window(window: CapturableWindowInfo, style: WindowCaptureStyle, includeShadow: Bool)
    case cancelled
}

enum OverlayDragMode {
    case none
    case newSelection(start: CGPoint)
    case moveSelection(startCursor: CGPoint, initialRect: CGRect)
    case resizeHandle(index: Int, initialRect: CGRect)
    case drawAnnotation(tool: AnnotationTool, startInSelection: CGPoint)
}

@MainActor
final class AllInOneOverlayState: ObservableObject {
    @Published var mode: CaptureMode
    @Published var aspectRatio: AspectRatioPreset = .free
    @Published var showCrosshair: Bool
    @Published var showMagnifier: Bool
    @Published var showRGBColor: Bool = false
    @Published var freezeScreen: Bool
    @Published var windowStyle: WindowCaptureStyle
    @Published var windowShadow: Bool
    @Published var selectionRectLocal: CGRect? // top-left coordinates within active screen
    @Published var cursorLocal: CGPoint = .zero
    @Published var hoveredWindow: CapturableWindowInfo?
    @Published var isDraggingNewSelection = false

    // Inline quick annotation state (stored in selection-local top-left points)
    @Published var activeInlineTool: AnnotationTool? = nil
    @Published var inlineLayers: [AnnotationLayer] = []
    @Published var draftLayer: AnnotationLayer? = nil
    @Published var inlineColor: CodableColor = .red
    @Published var inlineStrokeWidth: CGFloat = 3.5
    @Published var inlineCounter: Int = 1
    @Published var pendingTextPoint: CGPoint? = nil
    @Published var pendingTextString: String = ""

    private var undoStack: [[AnnotationLayer]] = []
    private var redoStack: [[AnnotationLayer]] = []
    var dragMode: OverlayDragMode = .none
    var lastTapTime: TimeInterval = 0
    var lastTapLocation: CGPoint = .zero

    let lastSelection: LastSelectionRecord?
    let capturableWindows: [CapturableWindowInfo]
    let screenFrame: CGRect
    let displayID: UInt32
    let scaleFactor: CGFloat
    let randomizePixelate: Bool
    let defaultArrowStyle: ArrowStyle
    let defaultTextStyle: TextAnnotationStyle
    var frozenBackdrop: CGImage?

    static let inlineTools: [AnnotationTool] = [
        .rectangle, .ellipse, .arrow, .pencil, .highlighter, .pixelate, .text, .counter
    ]

    static let quickColors: [CodableColor] = [
        CodableColor(hex: "#FF3B30"),
        CodableColor(hex: "#FF9500"),
        CodableColor(hex: "#FFCC00"),
        CodableColor(hex: "#34C759"),
        CodableColor(hex: "#007AFF"),
        CodableColor(hex: "#1C1C1E"),
        CodableColor(hex: "#FFFFFF")
    ]

    init(
        initialMode: CaptureMode,
        settings: AppSettings,
        windows: [CapturableWindowInfo],
        screenFrame: CGRect,
        displayID: UInt32,
        scaleFactor: CGFloat,
        frozenBackdrop: CGImage?
    ) {
        self.mode = initialMode
        self.showCrosshair = settings.showCrosshair
        self.showMagnifier = settings.showMagnifier
        self.freezeScreen = settings.freezeScreen
        self.windowStyle = settings.windowCaptureStyle
        self.windowShadow = settings.windowCaptureIncludeShadow
        self.lastSelection = settings.lastSelection
        self.capturableWindows = windows
        self.screenFrame = screenFrame
        self.displayID = displayID
        self.scaleFactor = scaleFactor
        self.randomizePixelate = settings.randomizePixelate
        self.defaultArrowStyle = settings.defaultArrowStyle
        self.defaultTextStyle = settings.defaultTextStyle
        self.inlineColor = settings.defaultAnnotationColor
        self.inlineStrokeWidth = min(max(settings.defaultStrokeWidth, 2.0), 8.0)
        self.frozenBackdrop = frozenBackdrop
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEditingText: Bool { pendingTextPoint != nil }

    func appKitRect(fromLocal rect: CGRect) -> CGRect {
        let r = rect.standardized
        return CGRect(
            x: screenFrame.minX + r.minX,
            y: screenFrame.maxY - r.maxY,
            width: r.width,
            height: r.height
        )
    }

    func localRect(fromAppKit rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX - screenFrame.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    func clampRectToScreen(_ rect: CGRect) -> CGRect {
        let bounds = CGRect(origin: .zero, size: screenFrame.size)
        var r = rect.standardized
        r.size.width = min(max(r.width, 8), bounds.width)
        r.size.height = min(max(r.height, 8), bounds.height)
        r.origin.x = min(max(r.origin.x, 0), bounds.width - r.width)
        r.origin.y = min(max(r.origin.y, 0), bounds.height - r.height)
        return r
    }

    func clearSelection() {
        selectionRectLocal = nil
        activeInlineTool = nil
        inlineLayers.removeAll()
        draftLayer = nil
        undoStack.removeAll()
        redoStack.removeAll()
        inlineCounter = 1
        pendingTextPoint = nil
        pendingTextString = ""
        updateHoveredWindow(at: cursorLocal)
    }

    func restoreLastSelection() {
        guard let last = lastSelection else { return }
        let local = localRect(fromAppKit: last.appKitRect)
        let bounds = CGRect(origin: .zero, size: screenFrame.size)
        let clamped = local.intersection(bounds)
        if !clamped.isNull && clamped.width > 10 && clamped.height > 10 {
            selectionRectLocal = clamped
            if mode == .window || mode == .fullscreen {
                mode = .area
            }
        }
    }

    func updateHoveredWindow(at localPoint: CGPoint) {
        let globalAppKit = CGPoint(x: screenFrame.minX + localPoint.x, y: screenFrame.maxY - localPoint.y)
        hoveredWindow = capturableWindows.first(where: { $0.appKitFrame.contains(globalAppKit) })
    }

    func pushUndoSnapshot() {
        undoStack.append(inlineLayers)
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undoInline() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(inlineLayers)
        inlineLayers = prev
    }

    func redoInline() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(inlineLayers)
        inlineLayers = next
    }

    func commitPendingText() {
        guard let pt = pendingTextPoint else { return }
        let trimmed = pendingTextString.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingTextPoint = nil
        pendingTextString = ""
        guard !trimmed.isEmpty else { return }
        pushUndoSnapshot()
        let estW = max(60, CGFloat(trimmed.count) * 16 + 24)
        let layer = AnnotationLayer(
            kind: .text,
            rect: CGRect(x: pt.x, y: max(0, pt.y - 16), width: estW, height: 34),
            color: inlineColor,
            strokeWidth: inlineStrokeWidth,
            text: trimmed,
            fontSize: 18,
            textStyle: defaultTextStyle
        )
        inlineLayers.append(layer)
    }

    /// Crops the frozen backdrop at `selectionRectLocal` and returns both the raw crop and scaled vector layers.
    func extractCropAndScaledLayers() -> (rawCrop: CGImage, scaledLayers: [AnnotationLayer])? {
        guard let rect = selectionRectLocal?.standardized,
              rect.width >= 4, rect.height >= 4,
              let backdrop = frozenBackdrop else {
            return nil
        }

        let scaleX = CGFloat(backdrop.width) / max(screenFrame.width, 1)
        let scaleY = CGFloat(backdrop.height) / max(screenFrame.height, 1)
        let pxRect = CGRect(
            x: rect.minX * scaleX,
            y: rect.minY * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        ).integral.intersection(CGRect(x: 0, y: 0, width: backdrop.width, height: backdrop.height))

        guard !pxRect.isNull, pxRect.width >= 2, pxRect.height >= 2,
              let cropped = backdrop.cropping(to: pxRect) else {
            return nil
        }

        let scaled = inlineLayers.map { layer -> AnnotationLayer in
            var copy = layer
            copy.rect = CGRect(
                x: layer.rect.origin.x * scaleX,
                y: layer.rect.origin.y * scaleY,
                width: layer.rect.size.width * scaleX,
                height: layer.rect.size.height * scaleY
            )
            copy.startPoint = CGPoint(x: layer.startPoint.x * scaleX, y: layer.startPoint.y * scaleY)
            copy.endPoint = CGPoint(x: layer.endPoint.x * scaleX, y: layer.endPoint.y * scaleY)
            if let cp = layer.controlPoint {
                copy.controlPoint = CGPoint(x: cp.x * scaleX, y: cp.y * scaleY)
            }
            copy.points = layer.points.map { CGPoint(x: $0.x * scaleX, y: $0.y * scaleY) }
            copy.strokeWidth = layer.strokeWidth * scaleX
            copy.fontSize = layer.fontSize * scaleX
            copy.cornerRadius = layer.cornerRadius * scaleX
            return copy
        }

        return (cropped, scaled)
    }

    /// Produces the final composited Retina CGImage with all inline annotations baked cleanly.
    func renderFinalCroppedImage() -> CGImage? {
        commitPendingText()
        guard let (rawCrop, scaledLayers) = extractCropAndScaledLayers() else { return nil }
        if scaledLayers.isEmpty { return rawCrop }
        return AnnotationRenderer.render(baseImage: rawCrop, layers: scaledLayers) ?? rawCrop
    }
}

/// Interactive fullscreen capture overlay featuring:
/// - Concurrent zero-lag launch with automatic window hover detection & click-to-snap
/// - Persistent adjustable selection box with 8 live resize handles, drag-to-move, WASD/arrow 1px nudging
/// - Precision pixel magnifier with `C` color copy and `Shift` HEX/RGB toggle
/// - Docked Liquid Glass selection toolbar with inline annotation tools, Copy, Pin-in-place, Save, OCR, and More Edit
@MainActor
public final class AllInOneOverlayController {
    private var windows: [KeyableOverlayWindow] = []
    private var eventMonitor: Any?
    private var activeState: AllInOneOverlayState?
    private var completion: ((OverlaySelectionResult) -> Void)?

    public init() {}

    public func present(
        initialMode: CaptureMode,
        settings: AppSettings,
        captureService: ScreenCaptureService,
        completion: @escaping (OverlaySelectionResult) -> Void
    ) {
        dismiss()
        self.completion = completion

        Task { @MainActor in
            let mouse = NSEvent.mouseLocation
            let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens[0]
            let displayID = (targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
            let excluded = OverlayWindowRegistry.shared.excludedWindowIDs

            // Fetch capturable windows and frozen backdrop concurrently to cut startup latency in half
            async let windowsTask = (try? await captureService.listCapturableWindows(excludingWindowIDs: excluded)) ?? []
            async let backdropTask = try? await captureService.captureFullscreen(
                displayID: displayID,
                excludingWindowIDs: excluded,
                showsCursor: settings.showCursorInScreenshots,
                retina2x: settings.retinaScale2x
            )

            let windowsList = await windowsTask
            let backdrop = await backdropTask

            let state = AllInOneOverlayState(
                initialMode: initialMode,
                settings: settings,
                windows: windowsList,
                screenFrame: targetScreen.frame,
                displayID: displayID,
                scaleFactor: targetScreen.backingScaleFactor,
                frozenBackdrop: backdrop
            )
            state.cursorLocal = CGPoint(
                x: mouse.x - targetScreen.frame.minX,
                y: targetScreen.frame.maxY - mouse.y
            )
            state.updateHoveredWindow(at: state.cursorLocal)
            self.activeState = state

            let overlayWin = KeyableOverlayWindow(
                contentRect: targetScreen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: targetScreen
            )
            overlayWin.level = .screenSaver
            overlayWin.isOpaque = false
            overlayWin.backgroundColor = .clear
            overlayWin.hasShadow = false
            overlayWin.ignoresMouseEvents = false
            overlayWin.acceptsMouseMovedEvents = true
            overlayWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let rootView = AllInOneOverlayView(
                state: state,
                onDirectCopy: { [weak self] in self?.performDirectCopy() },
                onDirectPin: { [weak self] in self?.performDirectPin() },
                onDirectSave: { [weak self] in self?.performDirectSave() },
                onDirectOCR: { [weak self] in self?.performDirectOCR() },
                onDirectAnnotate: { [weak self] in self?.performDirectAnnotate() },
                onStartScrolling: { [weak self] in self?.performModeAction(.scrolling) },
                onConfirmModeAction: { [weak self] in self?.confirmCurrentState() },
                onConfirmWindow: { [weak self] win in
                    guard let self else { return }
                    self.finish(with: .window(window: win, style: state.windowStyle, includeShadow: state.windowShadow))
                },
                onConfirmFullscreen: { [weak self] in
                    self?.finish(with: .fullscreen(displayID: displayID))
                },
                onCancel: { [weak self] in
                    self?.finish(with: .cancelled)
                }
            )

            overlayWin.contentView = NSHostingView(rootView: rootView)
            OverlayWindowRegistry.shared.register(overlayWin)
            overlayWin.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.windows = [overlayWin]

            self.installEventMonitor()
        }
    }

    private func installEventMonitor() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .mouseMoved, .rightMouseDown]) { [weak self] event in
            guard let self, let state = self.activeState else { return event }

            if event.type == .mouseMoved {
                let mouse = NSEvent.mouseLocation
                let local = CGPoint(
                    x: mouse.x - state.screenFrame.minX,
                    y: state.screenFrame.maxY - mouse.y
                )
                state.cursorLocal = local
                if state.selectionRectLocal == nil && (state.mode == .area || state.mode == .window) {
                    state.updateHoveredWindow(at: local)
                }
                return event
            }

            if event.type == .rightMouseDown {
                if state.isEditingText {
                    state.pendingTextPoint = nil
                    state.pendingTextString = ""
                } else if state.activeInlineTool != nil {
                    state.activeInlineTool = nil
                } else if state.selectionRectLocal != nil {
                    state.clearSelection()
                } else {
                    self.finish(with: .cancelled)
                }
                return nil
            }

            if event.type == .flagsChanged {
                // Tap Shift while hovering (no selection) to toggle HEX / RGB color readout
                if state.selectionRectLocal == nil && event.modifierFlags.contains(.shift) && (event.keyCode == 56 || event.keyCode == 60) {
                    state.showRGBColor.toggle()
                }
                return event
            }

            // Keyboard handling
            if state.isEditingText {
                if event.keyCode == 53 { // Esc cancels inline text box
                    state.pendingTextPoint = nil
                    state.pendingTextString = ""
                    return nil
                }
                if event.keyCode == 36 || event.keyCode == 76 { // Enter commits text
                    state.commitPendingText()
                    return nil
                }
                return event
            }

            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

            // Command shortcuts
            if mods.contains(.command) {
                switch chars {
                case "z":
                    if mods.contains(.shift) {
                        state.redoInline()
                    } else {
                        state.undoInline()
                    }
                    return nil
                case "c":
                    if state.selectionRectLocal != nil {
                        self.performDirectCopy()
                    } else {
                        self.pickColorUnderCursor()
                    }
                    return nil
                case "s":
                    if state.selectionRectLocal != nil {
                        self.performDirectSave()
                        return nil
                    }
                default:
                    break
                }
            }

            switch event.keyCode {
            case 53: // Escape
                if state.activeInlineTool != nil {
                    state.activeInlineTool = nil
                } else {
                    self.finish(with: .cancelled)
                }
                return nil

            case 36, 76: // Return / Enter
                if state.selectionRectLocal != nil {
                    if state.mode == .area || state.mode == .window {
                        self.performDirectCopy()
                    } else {
                        self.confirmCurrentState()
                    }
                } else {
                    self.confirmCurrentState()
                }
                return nil

            case 99: // F3 pins selection in place immediately
                if state.selectionRectLocal != nil {
                    self.performDirectPin()
                    return nil
                }
                return event

            case 49: // Space toggles Area <-> Window when no selection
                if state.selectionRectLocal == nil {
                    state.mode = (state.mode == .window) ? .area : .window
                    state.updateHoveredWindow(at: state.cursorLocal)
                    return nil
                }
                return event

            case 123, 124, 125, 126: // Arrow keys: 1px nudge (Shift=10px, Option=resize)
                guard var rect = state.selectionRectLocal else { return event }
                let step: CGFloat = mods.contains(.shift) ? 10 : 1
                if mods.contains(.option) {
                    if event.keyCode == 123 { rect.size.width = max(12, rect.size.width - step) }
                    if event.keyCode == 124 { rect.size.width += step }
                    if event.keyCode == 125 { rect.size.height += step }
                    if event.keyCode == 126 { rect.size.height = max(12, rect.size.height - step) }
                } else {
                    if event.keyCode == 123 { rect.origin.x -= step }
                    if event.keyCode == 124 { rect.origin.x += step }
                    if event.keyCode == 125 { rect.origin.y += step }
                    if event.keyCode == 126 { rect.origin.y -= step }
                }
                state.selectionRectLocal = state.clampRectToScreen(rect)
                return nil

            default:
                // When selection is active, WASD nudges, T pins, O runs OCR, E opens editor
                if state.selectionRectLocal != nil {
                    switch chars {
                    case "w", "a", "s", "d":
                        guard var rect = state.selectionRectLocal else { return event }
                        let step: CGFloat = mods.contains(.shift) ? 10 : 1
                        if mods.contains(.option) {
                            if chars == "a" { rect.size.width = max(12, rect.size.width - step) }
                            if chars == "d" { rect.size.width += step }
                            if chars == "s" { rect.size.height += step }
                            if chars == "w" { rect.size.height = max(12, rect.size.height - step) }
                        } else {
                            if chars == "a" { rect.origin.x -= step }
                            if chars == "d" { rect.origin.x += step }
                            if chars == "s" { rect.origin.y += step }
                            if chars == "w" { rect.origin.y -= step }
                        }
                        state.selectionRectLocal = state.clampRectToScreen(rect)
                        return nil
                    case "t":
                        self.performDirectPin()
                        return nil
                    case "o":
                        self.performDirectOCR()
                        return nil
                    case "e":
                        self.performDirectAnnotate()
                        return nil
                    default:
                        return event
                    }
                }

                // When no selection yet: C copies color under cursor, 1-7 switches modes
                switch chars {
                case "c":
                    self.pickColorUnderCursor()
                    return nil
                case "1": state.mode = .area; return nil
                case "2": state.mode = .fullscreen; return nil
                case "3": state.mode = .window; state.updateHoveredWindow(at: state.cursorLocal); return nil
                case "4": state.mode = .scrolling; return nil
                case "5": state.mode = .selfTimer; return nil
                case "6": state.mode = .ocr; return nil
                case "7": state.mode = .record; return nil
                case "f": state.freezeScreen.toggle(); return nil
                case "g": state.showCrosshair.toggle(); return nil
                case "m": state.showMagnifier.toggle(); return nil
                case "r": state.restoreLastSelection(); return nil
                default: return event
                }
            }
        }
    }

    private func pickColorUnderCursor() {
        guard let state = activeState else { return }
        if let color = MagnifierLoupeView.sampleColor(
            in: state.frozenBackdrop,
            at: state.cursorLocal,
            scaleFactor: state.scaleFactor
        ) {
            let text = MagnifierLoupeView.formattedColor(color, rgb: state.showRGBColor)
            finish(with: .colorPicked(text: text))
        }
    }

    private func performDirectCopy() {
        guard let state = activeState,
              let rect = state.selectionRectLocal?.standardized,
              rect.width >= 4, rect.height >= 4 else { return }
        let appKit = state.appKitRect(fromLocal: rect)
        if let img = state.renderFinalCroppedImage() {
            finish(with: .directCopy(image: img, appKitRect: appKit, displayID: state.displayID))
        } else {
            finish(with: .area(appKitRect: appKit, displayID: state.displayID, frozenImage: state.frozenBackdrop, mode: .area))
        }
    }

    private func performDirectPin() {
        guard let state = activeState,
              let rect = state.selectionRectLocal?.standardized,
              rect.width >= 4, rect.height >= 4 else { return }
        let appKit = state.appKitRect(fromLocal: rect)
        if let img = state.renderFinalCroppedImage() {
            finish(with: .directPin(image: img, appKitRect: appKit, displayID: state.displayID))
        }
    }

    private func performDirectSave() {
        guard let state = activeState,
              let rect = state.selectionRectLocal?.standardized,
              rect.width >= 4, rect.height >= 4 else { return }
        let appKit = state.appKitRect(fromLocal: rect)
        if let img = state.renderFinalCroppedImage() {
            finish(with: .directSave(image: img, appKitRect: appKit, displayID: state.displayID))
        }
    }

    private func performDirectOCR() {
        guard let state = activeState,
              let rect = state.selectionRectLocal?.standardized,
              rect.width >= 4, rect.height >= 4 else { return }
        if let img = state.renderFinalCroppedImage() {
            finish(with: .directOCR(image: img))
        } else {
            let appKit = state.appKitRect(fromLocal: rect)
            finish(with: .area(appKitRect: appKit, displayID: state.displayID, frozenImage: state.frozenBackdrop, mode: .ocr))
        }
    }

    private func performDirectAnnotate() {
        guard let state = activeState,
              let rect = state.selectionRectLocal?.standardized,
              rect.width >= 4, rect.height >= 4 else { return }
        state.commitPendingText()
        let appKit = state.appKitRect(fromLocal: rect)
        if let (rawCrop, scaledLayers) = state.extractCropAndScaledLayers() {
            finish(with: .directAnnotate(baseImage: rawCrop, layers: scaledLayers, appKitRect: appKit, displayID: state.displayID))
        }
    }

    private func performModeAction(_ mode: CaptureMode) {
        guard let state = activeState,
              let rect = state.selectionRectLocal?.standardized,
              rect.width >= 8, rect.height >= 8 else { return }
        let appKit = state.appKitRect(fromLocal: rect)
        let frozen = state.freezeScreen ? state.frozenBackdrop : nil
        finish(with: .area(appKitRect: appKit, displayID: state.displayID, frozenImage: frozen, mode: mode))
    }

    private func confirmCurrentState() {
        guard let state = activeState else { return }
        switch state.mode {
        case .fullscreen:
            finish(with: .fullscreen(displayID: state.displayID))
        case .window:
            if let rect = state.selectionRectLocal?.standardized, rect.width >= 8, rect.height >= 8 {
                performDirectCopy()
            } else if let win = state.hoveredWindow {
                finish(with: .window(window: win, style: state.windowStyle, includeShadow: state.windowShadow))
            }
        case .area:
            if state.selectionRectLocal != nil {
                performDirectCopy()
            } else if let win = state.hoveredWindow {
                state.selectionRectLocal = state.clampRectToScreen(state.localRect(fromAppKit: win.appKitFrame))
            }
        case .ocr:
            if state.selectionRectLocal != nil {
                performDirectOCR()
            }
        case .scrolling, .selfTimer, .record:
            if let rect = state.selectionRectLocal?.standardized, rect.width >= 8, rect.height >= 8 {
                performModeAction(state.mode)
            } else if state.mode == .record || state.mode == .selfTimer {
                finish(with: .fullscreen(displayID: state.displayID))
            }
        }
    }

    private func finish(with result: OverlaySelectionResult) {
        let cb = completion
        completion = nil
        dismiss()
        cb?(result)
    }

    public func dismiss() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        activeState?.frozenBackdrop = nil
        for win in windows {
            OverlayWindowRegistry.shared.unregister(win)
            LiquidGlassHosting.teardownContentView(of: win)
            win.orderOut(nil)
        }
        windows.removeAll()
        activeState = nil
    }
}

// MARK: - Interactive Overlay View

private struct AllInOneOverlayView: View {
    @ObservedObject var state: AllInOneOverlayState
    let onDirectCopy: () -> Void
    let onDirectPin: () -> Void
    let onDirectSave: () -> Void
    let onDirectOCR: () -> Void
    let onDirectAnnotate: () -> Void
    let onStartScrolling: () -> Void
    let onConfirmModeAction: () -> Void
    let onConfirmWindow: (CapturableWindowInfo) -> Void
    let onConfirmFullscreen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // 1. Frozen Screen backdrop (default ON for zero-flicker precision & inline annotation)
                if state.freezeScreen, let frozen = state.frozenBackdrop {
                    Image(decorative: frozen, scale: state.scaleFactor)
                        .resizable()
                        .frame(width: geo.size.width, height: geo.size.height)
                }

                // 2. Dimmed veil with crisp cutout for selection or auto-snapped hovered window
                dimmedCutoutLayer(in: geo.size)
                    .allowsHitTesting(false)

                // 3. Precision Crosshair guides (only when no selection box exists)
                if state.showCrosshair && state.selectionRectLocal == nil && state.mode != .window && state.mode != .fullscreen {
                    crosshairView(in: geo.size)
                        .allowsHitTesting(false)
                }

                // 4. Auto-detected Window Hover highlight (works in BOTH default .area and .window mode!)
                if state.selectionRectLocal == nil && (state.mode == .area || state.mode == .window),
                   let win = state.hoveredWindow {
                    windowHoverHighlight(win: win, in: geo.size)
                        .allowsHitTesting(false)
                }

                // 5. Inline vector & redaction annotation preview clipped cleanly to selection box
                if let rect = state.selectionRectLocal?.standardized, rect.width > 2, rect.height > 2 {
                    inlineAnnotationCanvas(for: rect)
                        .allowsHitTesting(false)
                }

                // 6. Active selection border, 8 handles, and live dimensions pill
                if let rawRect = state.selectionRectLocal {
                    let rect = rawRect.standardized
                    if rect.width > 2 && rect.height > 2 {
                        selectionBoxChrome(rect: rect, screenSize: geo.size)
                            .allowsHitTesting(false)
                    }
                }

                // 7. Interactive Hit Layer (handles new selection, click-to-snap window, move, 8-handle resize, inline drawing, double-click copy)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                handleDragChanged(value, screenSize: geo.size)
                            }
                            .onEnded { value in
                                handleDragEnded(value)
                            }
                    )

                // 8. Live inline TextField when placing text directly inside the selection
                if let rect = state.selectionRectLocal?.standardized,
                   let textPt = state.pendingTextPoint {
                    inlineTextInputView(at: textPt, inside: rect)
                }

                // 9. Magnifier Loupe beside cursor (visible while aiming or dragging a new selection)
                if state.showMagnifier && (state.selectionRectLocal == nil || state.isDraggingNewSelection) && state.mode != .fullscreen {
                    let offsetX: CGFloat = (state.cursorLocal.x + 175 > geo.size.width) ? -98 : 98
                    let offsetY: CGFloat = (state.cursorLocal.y + 195 > geo.size.height) ? -105 : 105
                    MagnifierLoupeView(
                        backdropImage: state.frozenBackdrop,
                        cursorPointInScreen: state.cursorLocal,
                        screenSize: geo.size,
                        scaleFactor: state.scaleFactor,
                        showRGBFormat: state.showRGBColor
                    )
                    .position(
                        x: min(max(state.cursorLocal.x + offsetX, 88), geo.size.width - 88),
                        y: min(max(state.cursorLocal.y + offsetY, 102), geo.size.height - 102)
                    )
                    .allowsHitTesting(false)
                }

                // 10. Docked Liquid Glass Selection Toolbar (appears right beside the selection box!)
                if let rect = state.selectionRectLocal?.standardized,
                   rect.width >= 10, rect.height >= 10,
                   !state.isDraggingNewSelection {
                    dockedSelectionToolbar(for: rect, in: geo.size)
                }

                // 11. Bottom Mode-Switcher Pill (only shown BEFORE selection to keep screen clean)
                if state.selectionRectLocal == nil {
                    VStack(spacing: 10) {
                        Spacer()
                        LiquidGlassContainer(spacing: 12) {
                            HStack(spacing: 10) {
                                primaryModePill
                                if state.mode == .window || state.mode == .fullscreen || state.mode == .record || state.mode == .selfTimer {
                                    secondaryModePill
                                }
                            }
                        }
                        .padding(.bottom, 38)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Unified Pointer Interaction Engine

    private func handleDragChanged(_ value: DragGesture.Value, screenSize: CGSize) {
        state.cursorLocal = value.location

        if case .none = state.dragMode {
            // First event of drag/click: classify intent
            if state.mode == .fullscreen { return }

            if state.isEditingText {
                state.commitPendingText()
            }

            if let rect = state.selectionRectLocal?.standardized {
                // 1. Check 8 resize handles first (generous 11pt hit radius)
                if let handleIdx = hitTestHandle(at: value.startLocation, in: rect) {
                    state.dragMode = .resizeHandle(index: handleIdx, initialRect: rect)
                } else if rect.contains(value.startLocation) {
                    // 2. Inside selection: draw inline annotation OR move selection
                    if let tool = state.activeInlineTool {
                        let ptInSel = CGPoint(x: value.startLocation.x - rect.minX, y: value.startLocation.y - rect.minY)
                        if tool == .text {
                            state.pendingTextPoint = ptInSel
                            state.pendingTextString = ""
                            state.dragMode = .none
                            return
                        } else if tool == .counter {
                            state.pushUndoSnapshot()
                            let r: CGFloat = 15
                            let layer = AnnotationLayer(
                                kind: .counter,
                                rect: CGRect(x: ptInSel.x - r, y: ptInSel.y - r, width: r * 2, height: r * 2),
                                color: state.inlineColor,
                                strokeWidth: state.inlineStrokeWidth,
                                counterNumber: state.inlineCounter
                            )
                            state.inlineCounter += 1
                            state.inlineLayers.append(layer)
                            state.dragMode = .none
                            return
                        } else {
                            state.dragMode = .drawAnnotation(tool: tool, startInSelection: ptInSel)
                            state.draftLayer = makeInlineLayer(tool: tool, start: ptInSel, current: ptInSel, existingPoints: [ptInSel])
                        }
                    } else {
                        state.dragMode = .moveSelection(startCursor: value.startLocation, initialRect: rect)
                    }
                } else {
                    // 3. Clicked outside existing selection (when not in drawing mode) -> start new selection
                    if state.activeInlineTool == nil {
                        state.clearSelection()
                        state.isDraggingNewSelection = true
                        state.dragMode = .newSelection(start: value.startLocation)
                    }
                }
            } else {
                // No selection yet
                if state.mode == .window {
                    state.updateHoveredWindow(at: value.location)
                    return
                }
                state.isDraggingNewSelection = true
                state.dragMode = .newSelection(start: value.startLocation)
            }
        }

        // Apply active drag mode
        switch state.dragMode {
        case .none:
            break

        case .newSelection(let start):
            let dist = hypot(value.location.x - start.x, value.location.y - start.y)
            if dist >= 4 {
                state.selectionRectLocal = constrainedRect(from: start, to: value.location, aspect: state.aspectRatio.ratio)
            }

        case .moveSelection(let startCursor, let initialRect):
            let dx = value.location.x - startCursor.x
            let dy = value.location.y - startCursor.y
            let moved = initialRect.offsetBy(dx: dx, dy: dy)
            state.selectionRectLocal = state.clampRectToScreen(moved)

        case .resizeHandle(let index, let initialRect):
            state.selectionRectLocal = resizedRect(initial: initialRect, handleIndex: index, to: value.location, aspect: state.aspectRatio.ratio, screenSize: screenSize)

        case .drawAnnotation(let tool, let startInSel):
            guard let rect = state.selectionRectLocal?.standardized else { return }
            let clampedX = min(max(value.location.x - rect.minX, 0), rect.width)
            let clampedY = min(max(value.location.y - rect.minY, 0), rect.height)
            let cur = CGPoint(x: clampedX, y: clampedY)
            var pts = state.draftLayer?.points ?? [startInSel]
            if tool == .pencil || tool == .highlighter {
                if let last = pts.last, hypot(cur.x - last.x, cur.y - last.y) >= 2.0 {
                    pts.append(cur)
                }
            }
            state.draftLayer = makeInlineLayer(tool: tool, start: startInSel, current: cur, existingPoints: pts)
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        let finishedMode = state.dragMode
        state.dragMode = .none
        state.isDraggingNewSelection = false

        if state.mode == .fullscreen {
            onConfirmFullscreen()
            return
        }

        if state.mode == .window && state.selectionRectLocal == nil {
            state.updateHoveredWindow(at: value.location)
            if let win = state.hoveredWindow {
                onConfirmWindow(win)
            }
            return
        }

        switch finishedMode {
        case .newSelection(let start):
            let dist = hypot(value.location.x - start.x, value.location.y - start.y)
            if dist < 5 {
                // Single click without dragging -> snap cleanly to the auto-detected window under cursor!
                state.updateHoveredWindow(at: value.location)
                if let win = state.hoveredWindow {
                    state.selectionRectLocal = state.clampRectToScreen(state.localRect(fromAppKit: win.appKitFrame))
                }
            } else if let rect = state.selectionRectLocal?.standardized, rect.width >= 8, rect.height >= 8 {
                state.selectionRectLocal = state.clampRectToScreen(rect)
                // If user explicitly entered OCR mode, run OCR right away or let them confirm
                if state.mode == .ocr {
                    onDirectOCR()
                }
            } else {
                state.selectionRectLocal = nil
            }

        case .moveSelection(let startCursor, _):
            let dist = hypot(value.location.x - startCursor.x, value.location.y - startCursor.y)
            if dist < 4 {
                // Detect double-click inside selection -> instant Copy & Finish!
                let now = CACurrentMediaTime()
                if now - state.lastTapTime < 0.32 && hypot(value.location.x - state.lastTapLocation.x, value.location.y - state.lastTapLocation.y) < 12 {
                    state.lastTapTime = 0
                    if state.mode == .area || state.mode == .window {
                        onDirectCopy()
                    } else {
                        onConfirmModeAction()
                    }
                } else {
                    state.lastTapTime = now
                    state.lastTapLocation = value.location
                }
            }

        case .drawAnnotation:
            if let draft = state.draftLayer {
                let valid = (draft.kind == .pencil || draft.kind == .highlighter)
                    ? draft.points.count >= 2
                    : (draft.kind == .arrow || draft.kind == .line
                        ? hypot(draft.endPoint.x - draft.startPoint.x, draft.endPoint.y - draft.startPoint.y) >= 5
                        : (draft.rect.width >= 5 && draft.rect.height >= 5))
                if valid {
                    state.pushUndoSnapshot()
                    state.inlineLayers.append(draft)
                }
            }
            state.draftLayer = nil

        case .resizeHandle, .none:
            break
        }
    }

    private func makeInlineLayer(tool: AnnotationTool, start: CGPoint, current: CGPoint, existingPoints: [CGPoint]) -> AnnotationLayer {
        let rect = CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
        let kind: AnnotationLayerKind
        switch tool {
        case .rectangle: kind = .rectangle
        case .ellipse: kind = .ellipse
        case .arrow: kind = .arrow
        case .pencil: kind = .pencil
        case .highlighter: kind = .highlighter
        case .pixelate: kind = .pixelate
        default: kind = .rectangle
        }
        return AnnotationLayer(
            kind: kind,
            rect: rect,
            startPoint: start,
            endPoint: current,
            points: existingPoints,
            color: tool == .highlighter ? CodableColor(hex: "#FDE047") : state.inlineColor,
            strokeWidth: tool == .highlighter ? max(16, state.inlineStrokeWidth * 4.5) : state.inlineStrokeWidth,
            cornerRadius: 4,
            opacity: tool == .highlighter ? 0.42 : 1.0,
            arrowStyle: state.defaultArrowStyle,
            randomizePixelate: state.randomizePixelate,
            randomSeed: UInt64.random(in: 1...999_999)
        )
    }

    // MARK: - Inline Vector & Redaction Live Canvas

    private func inlineAnnotationCanvas(for selRect: CGRect) -> some View {
        let allLayers = state.inlineLayers + (state.draftLayer.map { [$0] } ?? [])
        return Canvas { ctx, _ in
            for layer in allLayers {
                drawPreviewLayer(layer, in: &ctx)
            }
        }
        .frame(width: selRect.width, height: selRect.height)
        .clipped()
        .position(x: selRect.midX, y: selRect.midY)
    }

    private func drawPreviewLayer(_ layer: AnnotationLayer, in ctx: inout GraphicsContext) {
        let swiftColor = layer.color.swiftUIColor.opacity(layer.opacity)
        switch layer.kind {
        case .rectangle:
            let path = RoundedRectangle(cornerRadius: layer.cornerRadius, style: .continuous).path(in: layer.rect)
            ctx.stroke(path, with: .color(swiftColor), lineWidth: layer.strokeWidth)

        case .ellipse:
            ctx.stroke(Path(ellipseIn: layer.rect), with: .color(swiftColor), lineWidth: layer.strokeWidth)

        case .arrow:
            var linePath = Path()
            linePath.move(to: layer.startPoint)
            linePath.addLine(to: layer.endPoint)
            ctx.stroke(linePath, with: .color(swiftColor), style: StrokeStyle(lineWidth: layer.strokeWidth, lineCap: .round))

            let dx = layer.endPoint.x - layer.startPoint.x
            let dy = layer.endPoint.y - layer.startPoint.y
            let angle = atan2(dy, dx)
            let headLen = max(12, layer.strokeWidth * 3.8)
            let spread: CGFloat = .pi / 6.5
            let p1 = CGPoint(x: layer.endPoint.x - headLen * cos(angle - spread), y: layer.endPoint.y - headLen * sin(angle - spread))
            let p2 = CGPoint(x: layer.endPoint.x - headLen * cos(angle + spread), y: layer.endPoint.y - headLen * sin(angle + spread))
            var head = Path()
            head.move(to: layer.endPoint)
            head.addLine(to: p1)
            head.addLine(to: p2)
            head.closeSubpath()
            ctx.fill(head, with: .color(swiftColor))

        case .pencil, .highlighter:
            guard layer.points.count >= 2 else { return }
            var path = Path()
            path.move(to: layer.points[0])
            for pt in layer.points.dropFirst() {
                path.addLine(to: pt)
            }
            ctx.stroke(path, with: .color(swiftColor), style: StrokeStyle(lineWidth: layer.strokeWidth, lineCap: .round, lineJoin: .round))

        case .pixelate:
            // Crisp live checkerboard preview (baked with true randomized pixelation on export)
            let cell: CGFloat = 9
            let r = layer.rect.standardized
            ctx.fill(Path(r), with: .color(.black.opacity(0.45)))
            var row = 0
            var y = r.minY
            while y < r.maxY {
                var col = 0
                var x = r.minX
                while x < r.maxX {
                    let tile = CGRect(x: x, y: y, width: min(cell, r.maxX - x), height: min(cell, r.maxY - y))
                    let bright = ((row + col) % 2 == 0)
                    ctx.fill(Path(tile), with: .color(bright ? .white.opacity(0.38) : .black.opacity(0.42)))
                    x += cell
                    col += 1
                }
                y += cell
                row += 1
            }
            ctx.stroke(Path(r), with: .color(.white.opacity(0.65)), lineWidth: 1)

        case .counter:
            let r = layer.rect
            ctx.fill(Path(ellipseIn: r), with: .color(swiftColor))
            ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 1.5)
            let text = Text("\(layer.counterNumber)").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
            ctx.draw(text, at: CGPoint(x: r.midX, y: r.midY), anchor: .center)

        case .text:
            let r = layer.rect
            let pill = RoundedRectangle(cornerRadius: 6, style: .continuous).path(in: r)
            ctx.fill(pill, with: .color(swiftColor))
            let txt = Text(layer.text).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
            ctx.draw(txt, at: CGPoint(x: r.midX, y: r.midY), anchor: .center)

        default:
            break
        }
    }

    private func inlineTextInputView(at pt: CGPoint, inside selRect: CGRect) -> some View {
        HStack(spacing: 4) {
            TextField("输入标注文字…", text: $state.pendingTextString)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(minWidth: 110, maxWidth: 260)
                .onSubmit { state.commitPendingText() }

            Button {
                state.commitPendingText()
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(state.inlineColor.swiftUIColor.opacity(0.92), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.75), lineWidth: 1))
        .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
        .position(
            x: min(max(selRect.minX + pt.x + 65, selRect.minX + 70), max(selRect.minX + 70, selRect.maxX - 70)),
            y: min(max(selRect.minY + pt.y, selRect.minY + 20), max(selRect.minY + 20, selRect.maxY - 20))
        )
    }

    // MARK: - Docked Liquid Glass Selection Toolbar

    private func dockedSelectionToolbar(for rect: CGRect, in screenSize: CGSize) -> some View {
        let isStandardCapture = (state.mode == .area || state.mode == .window)
        let toolbarHeight: CGFloat = 42
        let subBarHeight: CGFloat = (state.activeInlineTool != nil && isStandardCapture) ? 36 : 0
        let totalHeight = toolbarHeight + (subBarHeight > 0 ? subBarHeight + 6 : 0)

        let placeBelow = (rect.maxY + 10 + totalHeight) < (screenSize.height - 12)
        let placeAbove = !placeBelow && (rect.minY - 10 - totalHeight) > 12

        let anchorY: CGFloat
        if placeBelow {
            anchorY = rect.maxY + 10 + totalHeight * 0.5
        } else if placeAbove {
            anchorY = rect.minY - 10 - totalHeight * 0.5
        } else {
            anchorY = rect.maxY - 14 - totalHeight * 0.5
        }

        let estHalfW: CGFloat = isStandardCapture ? 315 : 170
        let anchorX = min(max(rect.maxX - estHalfW, estHalfW + 16), screenSize.width - estHalfW - 16)

        return VStack(spacing: 6) {
            if !placeBelow && subBarHeight > 0 {
                inlineStyleSubPill
            }

            LiquidGlassContainer(spacing: 6) {
                HStack(spacing: 3) {
                    if isStandardCapture {
                        // Inline Quick Annotation Tools
                        ForEach(AllInOneOverlayState.inlineTools) { tool in
                            let active = state.activeInlineTool == tool
                            Button {
                                if state.isEditingText { state.commitPendingText() }
                                state.activeInlineTool = active ? nil : tool
                            } label: {
                                Image(systemName: tool.symbolName)
                                    .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? .white : .primary)
                                    .frame(width: 30, height: 30)
                                    .background(active ? Color(hex: "#007AFF") : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help(tool.displayName)
                        }

                        // Undo inline annotation
                        Button {
                            state.undoInline()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.primary.opacity(state.canUndo ? 0.9 : 0.3))
                                .frame(width: 28, height: 30)
                        }
                        .buttonStyle(.plain)
                        .disabled(!state.canUndo)
                        .help("撤销标注 (⌘Z)")

                        toolbarDivider

                        // OCR, Scrolling Capture, Full Editor
                        toolbarIconButton("text.viewfinder", help: "识别文字 OCR (O)", action: onDirectOCR)
                        toolbarIconButton("arrow.up.and.down.text.horizontal", help: "滚动长截图", action: onStartScrolling)
                        toolbarIconButton("slider.horizontal.3", help: "更多编辑与背景美化 (E)", action: onDirectAnnotate)

                        toolbarDivider

                        // Save, Pin in place, Cancel, Copy Done
                        toolbarIconButton("square.and.arrow.down", help: "保存截图 (⌘S)", action: onDirectSave)

                        Button(action: onDirectPin) {
                            HStack(spacing: 4) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("贴图")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundColor(.primary)
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("原地置顶贴图 (T / F3)")

                        Button(action: onCancel) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(.secondary)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .help("取消 (Esc)")

                        Button(action: onDirectCopy) {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11.5, weight: .bold))
                                Text("复制")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Color(hex: "#007AFF"), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("复制到剪贴板 (Enter / 双击选区)")
                    } else {
                        // Dedicated mode confirmation bar (Scrolling / Record / Self-Timer / OCR)
                        Text("\(Int(rect.width)) × \(Int(rect.height))")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)

                        toolbarDivider

                        Button(action: onCancel) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11.5, weight: .bold))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)

                        Button(confirmButtonLabel) {
                            onConfirmModeAction()
                        }
                        .controlSize(.small)
                        .liquidGlassButton(prominent: true, tint: state.mode == .record ? .red : Color(hex: "#007AFF"))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .liquidGlassSurface(in: Capsule(), interactive: true)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 6)
            }

            if placeBelow && subBarHeight > 0 {
                inlineStyleSubPill
            }
        }
        .position(x: anchorX, y: anchorY)
    }

    private var inlineStyleSubPill: some View {
        HStack(spacing: 10) {
            // 3 quick stroke sizes
            HStack(spacing: 5) {
                ForEach([CGFloat(2.5), CGFloat(4.5), CGFloat(7.5)], id: \.self) { size in
                    let selected = abs(state.inlineStrokeWidth - size) < 1.0
                    Button {
                        state.inlineStrokeWidth = size
                    } label: {
                        Circle()
                            .fill(selected ? Color(hex: "#007AFF") : Color.primary.opacity(0.65))
                            .frame(width: size + 4, height: size + 4)
                            .frame(width: 20, height: 20)
                            .background(selected ? Color(hex: "#007AFF").opacity(0.18) : Color.clear, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }

            toolbarDivider

            // 7 quick annotation colors
            HStack(spacing: 6) {
                ForEach(AllInOneOverlayState.quickColors, id: \.self) { c in
                    let selected = state.inlineColor == c
                    Button {
                        state.inlineColor = c
                    } label: {
                        Circle()
                            .fill(c.swiftUIColor)
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(selected ? Color(hex: "#007AFF") : Color.primary.opacity(0.22), lineWidth: selected ? 2.2 : 0.8)
                                    .padding(selected ? -2.2 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .liquidGlassSurface(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.16))
            .frame(width: 0.75, height: 18)
            .padding(.horizontal, 4)
    }

    private func toolbarIconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundColor(.primary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Pre-Selection Bottom Mode Switcher Pill

    private var primaryModePill: some View {
        HStack(spacing: 4) {
            ForEach(CaptureMode.allCases) { mode in
                let isActive = state.mode == mode
                Button {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        state.mode = mode
                        if mode == .window || mode == .area {
                            state.updateHoveredWindow(at: state.cursorLocal)
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: mode.symbolName)
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 14.5, weight: isActive ? .semibold : .regular))
                        Text(mode.displayName)
                            .font(.system(size: 10, weight: isActive ? .semibold : .medium))
                    }
                    .foregroundColor(isActive ? .white : .primary)
                    .frame(minWidth: 48, minHeight: 40)
                    .padding(.horizontal, 7)
                    .background(isActive ? Color(hex: "#007AFF") : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            toolbarDivider

            hudToggleIcon(symbol: "snowflake", active: state.freezeScreen, help: "冻结屏幕 (F)") {
                state.freezeScreen.toggle()
            }
            hudToggleIcon(symbol: "plus", active: state.showCrosshair, help: "十字准星 (G)") {
                state.showCrosshair.toggle()
            }
            hudToggleIcon(symbol: "magnifyingglass", active: state.showMagnifier, help: "像素放大镜 (M)") {
                state.showMagnifier.toggle()
            }
            if state.lastSelection != nil {
                hudToggleIcon(symbol: "arrow.counterclockwise", active: false, help: "恢复上次选区 (R)") {
                    state.restoreLastSelection()
                }
            }

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .liquidGlassSurface(in: Circle(), clear: true, interactive: true)
            .padding(.leading, 2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlassSurface(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.26), radius: 20, y: 8)
    }

    private var secondaryModePill: some View {
        HStack(spacing: 10) {
            if state.mode == .window {
                Picker("", selection: $state.windowStyle) {
                    Text("透明背景").tag(WindowCaptureStyle.transparent)
                    Text("壁纸背景").tag(WindowCaptureStyle.withBackground)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)

                Toggle("阴影", isOn: $state.windowShadow)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11, weight: .medium))
            } else {
                Button(confirmButtonLabel) {
                    onConfirmModeAction()
                }
                .controlSize(.small)
                .liquidGlassButton(prominent: true, tint: state.mode == .record ? .red : Color(hex: "#007AFF"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlassSurface(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.26), radius: 16, y: 6)
    }

    private var confirmButtonLabel: String {
        switch state.mode {
        case .record: return "开始录制"
        case .scrolling: return "开始长截图"
        case .ocr: return "识别文字"
        case .selfTimer: return "开始倒计时"
        case .fullscreen: return "截取全屏"
        default: return "立即捕获"
        }
    }

    private func hudToggleIcon(symbol: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(active ? .white : .primary.opacity(0.75))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .liquidGlassSurface(in: Circle(), clear: !active, interactive: true, tint: active ? Color(hex: "#007AFF") : nil)
        .help(help)
    }

    // MARK: - Window Hover, Cutout Veil & Selection Chrome

    private func windowHoverHighlight(win: CapturableWindowInfo, in screenSize: CGSize) -> some View {
        let local = state.localRect(fromAppKit: win.appKitFrame)
        let isExplicitWindow = (state.mode == .window)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(hex: "#007AFF").opacity(isExplicitWindow ? 0.16 : 0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color(hex: "#007AFF").opacity(isExplicitWindow ? 0.95 : 0.85), lineWidth: isExplicitWindow ? 2.5 : 2)
                )
                .frame(width: max(10, local.width), height: max(10, local.height))
                .position(x: local.midX, y: local.midY)

            HStack(spacing: 6) {
                Image(systemName: "macwindow")
                    .font(.system(size: 10.5))
                Text(win.title.isEmpty ? win.appName : "\(win.appName) · \(win.title)")
                    .lineLimit(1)
                Text("\(Int(local.width))×\(Int(local.height))")
                    .font(.system(size: 10, design: .monospaced))
                    .opacity(0.8)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(Color.black.opacity(0.75), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.5))
            .position(
                x: min(max(local.minX + 120, 120), screenSize.width - 120),
                y: max(local.minY - 18, 22)
            )
        }
    }

    private func dimmedCutoutLayer(in size: CGSize) -> some View {
        Canvas { context, canvasSize in
            var path = Path(CGRect(origin: .zero, size: canvasSize))
            if let rect = state.selectionRectLocal?.standardized, rect.width > 2, rect.height > 2 {
                path.addRect(rect)
            } else if (state.mode == .area || state.mode == .window), let win = state.hoveredWindow {
                let local = state.localRect(fromAppKit: win.appKitFrame)
                path.addRoundedRect(in: local, cornerSize: CGSize(width: 8, height: 8))
            }
            context.fill(path, with: .color(.black.opacity(0.34)), style: FillStyle(eoFill: true))
        }
    }

    private func crosshairView(in size: CGSize) -> some View {
        Canvas { context, canvasSize in
            var path = Path()
            path.move(to: CGPoint(x: state.cursorLocal.x, y: 0))
            path.addLine(to: CGPoint(x: state.cursorLocal.x, y: canvasSize.height))
            path.move(to: CGPoint(x: 0, y: state.cursorLocal.y))
            path.addLine(to: CGPoint(x: canvasSize.width, y: state.cursorLocal.y))
            context.stroke(path, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
        }
    }

    private func selectionBoxChrome(rect: CGRect, screenSize: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Color(hex: "#007AFF"), lineWidth: 1.75)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)

            // 8 interactive corner & edge handles
            ForEach(0..<8, id: \.self) { idx in
                let pt = handlePoint(index: idx, in: rect)
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color(hex: "#007AFF"), lineWidth: 1.6))
                    .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                    .position(pt)
            }

            // Crisp live dimension badge anchored top-left above selection
            HStack(spacing: 6) {
                Text("\(Int(round(rect.width))) × \(Int(round(rect.height)))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                if state.activeInlineTool == nil {
                    Text("双击复制 · 右键重选")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.72))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Color.black.opacity(0.76), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
            .position(
                x: min(max(rect.minX + 102, 106), screenSize.width - 106),
                y: rect.minY > 30 ? rect.minY - 16 : rect.minY + 18
            )
        }
    }

    // MARK: - Handle Hit-Testing & Geometry Helpers

    private func handlePoint(index: Int, in r: CGRect) -> CGPoint {
        switch index {
        case 0: return CGPoint(x: r.minX, y: r.minY) // NW
        case 1: return CGPoint(x: r.midX, y: r.minY) // N
        case 2: return CGPoint(x: r.maxX, y: r.minY) // NE
        case 3: return CGPoint(x: r.maxX, y: r.midY) // E
        case 4: return CGPoint(x: r.maxX, y: r.maxY) // SE
        case 5: return CGPoint(x: r.midX, y: r.maxY) // S
        case 6: return CGPoint(x: r.minX, y: r.maxY) // SW
        default: return CGPoint(x: r.minX, y: r.midY) // W
        }
    }

    private func hitTestHandle(at point: CGPoint, in rect: CGRect) -> Int? {
        for idx in 0..<8 {
            let hp = handlePoint(index: idx, in: rect)
            if hypot(point.x - hp.x, point.y - hp.y) <= 11 {
                return idx
            }
        }
        return nil
    }

    private func resizedRect(initial r: CGRect, handleIndex: Int, to pt: CGPoint, aspect: CGFloat?, screenSize: CGSize) -> CGRect {
        let cx = min(max(pt.x, 0), screenSize.width)
        let cy = min(max(pt.y, 0), screenSize.height)
        var minX = r.minX
        var maxX = r.maxX
        var minY = r.minY
        var maxY = r.maxY

        switch handleIndex {
        case 0: minX = cx; minY = cy // NW
        case 1: minY = cy            // N
        case 2: maxX = cx; minY = cy // NE
        case 3: maxX = cx            // E
        case 4: maxX = cx; maxY = cy // SE
        case 5: maxY = cy            // S
        case 6: minX = cx; maxY = cy // SW
        default: minX = cx           // W
        }

        var result = CGRect(
            x: min(minX, maxX),
            y: min(minY, maxY),
            width: max(12, abs(maxX - minX)),
            height: max(12, abs(maxY - minY))
        )
        if let aspect {
            result.size.height = max(12, result.width / aspect)
        }
        return state.clampRectToScreen(result)
    }

    private func constrainedRect(from start: CGPoint, to end: CGPoint, aspect: CGFloat?) -> CGRect {
        let dx = end.x - start.x
        var dy = end.y - start.y
        if let aspect {
            let absH = abs(dx) / aspect
            dy = (dy >= 0 ? 1 : -1) * absH
        }
        return CGRect(x: start.x, y: start.y, width: dx, height: dy).standardized
    }
}

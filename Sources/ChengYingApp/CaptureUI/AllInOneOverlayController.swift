import AppKit
import ChengYingCore
import Combine
import CoreGraphics
import SwiftUI

public enum OverlaySelectionResult {
    case area(appKitRect: CGRect, displayID: UInt32, frozenImage: CGImage?, mode: CaptureMode)
    case fullscreen(displayID: UInt32)
    case window(window: CapturableWindowInfo, style: WindowCaptureStyle, includeShadow: Bool)
    case cancelled
}

@MainActor
final class AllInOneOverlayState: ObservableObject {
    @Published var mode: CaptureMode
    @Published var aspectRatio: AspectRatioPreset = .free
    @Published var showCrosshair: Bool
    @Published var showMagnifier: Bool
    @Published var freezeScreen: Bool
    @Published var windowStyle: WindowCaptureStyle
    @Published var windowShadow: Bool
    @Published var selectionRectLocal: CGRect? // top-left coordinates within active screen
    @Published var cursorLocal: CGPoint = .zero
    @Published var hoveredWindow: CapturableWindowInfo?
    @Published var isDragging = false
    var dragStartLocal: CGPoint?

    let lastSelection: LastSelectionRecord?
    let capturableWindows: [CapturableWindowInfo]
    let screenFrame: CGRect
    let displayID: UInt32
    let scaleFactor: CGFloat
    var frozenBackdrop: CGImage?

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
        self.frozenBackdrop = frozenBackdrop
    }

    /// Converts top-left screen-local selection rect to AppKit global coordinates.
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
}

/// Fullscreen Fullscreen multi-mode area, window, scrolling, OCR, and recording selection overlay.
/// Renders compact Liquid Glass floating controls, crosshair guides, live magnifier loupe,
/// window highlight mode, freeze-screen backdrop, and Restore Last Selection.
@MainActor
public final class AllInOneOverlayController {
    private var windows: [KeyableOverlayWindow] = []
    private var keyMonitor: Any?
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
            // Pick active screen where mouse cursor currently sits
            let mouse = NSEvent.mouseLocation
            let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens[0]
            let displayID = (targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()

            let excluded = OverlayWindowRegistry.shared.excludedWindowIDs
            let windowsList = (try? await captureService.listCapturableWindows(excludingWindowIDs: excluded)) ?? []

            // Capture backdrop for Magnifier loupe & Freeze Screen mode
            let backdrop = try? await captureService.captureFullscreen(
                displayID: displayID,
                excludingWindowIDs: excluded,
                showsCursor: false,
                retina2x: true
            )

            let state = AllInOneOverlayState(
                initialMode: initialMode,
                settings: settings,
                windows: windowsList,
                screenFrame: targetScreen.frame,
                displayID: displayID,
                scaleFactor: targetScreen.backingScaleFactor,
                frozenBackdrop: backdrop
            )
            // Initialize cursor position inside screen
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
                onConfirmSelection: { [weak self] in self?.confirmCurrentState() },
                onConfirmWindow: { [weak self] win in
                    guard let self else { return }
                    let style = state.windowStyle
                    let shadow = state.windowShadow
                    self.finish(with: .window(window: win, style: style, includeShadow: shadow))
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

            self.installKeyMonitor()
        }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { [weak self] event in
            guard let self, let state = self.activeState else { return event }
            if event.type == .mouseMoved {
                let mouse = NSEvent.mouseLocation
                let local = CGPoint(
                    x: mouse.x - state.screenFrame.minX,
                    y: state.screenFrame.maxY - mouse.y
                )
                state.cursorLocal = local
                if state.mode == .window {
                    state.updateHoveredWindow(at: local)
                }
                return event
            }

            switch event.keyCode {
            case 53: // Escape
                self.finish(with: .cancelled)
                return nil
            case 36, 76: // Return / Enter
                self.confirmCurrentState()
                return nil
            case 49: // Space toggles Area <-> Window selection
                state.mode = (state.mode == .window) ? .area : .window
                state.updateHoveredWindow(at: state.cursorLocal)
                return nil
            case 123, 124, 125, 126: // Arrow keys nudge selection
                guard var rect = state.selectionRectLocal else { return event }
                let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
                if event.keyCode == 123 { rect.origin.x -= step }
                if event.keyCode == 124 { rect.origin.x += step }
                if event.keyCode == 125 { rect.origin.y += step }
                if event.keyCode == 126 { rect.origin.y -= step }
                state.selectionRectLocal = rect
                return nil
            default:
                let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
                switch chars {
                case "1": state.mode = .area; return nil
                case "2": state.mode = .fullscreen; return nil
                case "3": state.mode = .window; state.updateHoveredWindow(at: state.cursorLocal); return nil
                case "4": state.mode = .scrolling; return nil
                case "5": state.mode = .selfTimer; return nil
                case "6": state.mode = .ocr; return nil
                case "7": state.mode = .record; return nil
                case "f": state.freezeScreen.toggle(); return nil
                case "c": state.showCrosshair.toggle(); return nil
                case "m": state.showMagnifier.toggle(); return nil
                case "r": state.restoreLastSelection(); return nil
                default: return event
                }
            }
        }
    }

    private func confirmCurrentState() {
        guard let state = activeState else { return }
        switch state.mode {
        case .fullscreen:
            finish(with: .fullscreen(displayID: state.displayID))
        case .window:
            if let win = state.hoveredWindow {
                finish(with: .window(window: win, style: state.windowStyle, includeShadow: state.windowShadow))
            }
        case .area, .scrolling, .selfTimer, .ocr, .record:
            if let rect = state.selectionRectLocal?.standardized, rect.width >= 8, rect.height >= 8 {
                let appKit = state.appKitRect(fromLocal: rect)
                let frozen = state.freezeScreen ? state.frozenBackdrop : nil
                finish(with: .area(appKitRect: appKit, displayID: state.displayID, frozenImage: frozen, mode: state.mode))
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
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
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

private struct AllInOneOverlayView: View {
    @ObservedObject var state: AllInOneOverlayState
    let onConfirmSelection: () -> Void
    let onConfirmWindow: (CapturableWindowInfo) -> Void
    let onConfirmFullscreen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // Optional Freeze Screen static backdrop
                if state.freezeScreen, let frozen = state.frozenBackdrop {
                    Image(decorative: frozen, scale: state.scaleFactor)
                        .resizable()
                        .frame(width: geo.size.width, height: geo.size.height)
                }

                // Dimmed veil with cutout for selection or hovered window
                dimmedCutoutLayer(in: geo.size)
                    .allowsHitTesting(false)

                // Precision Crosshair guides
                if state.showCrosshair && state.mode != .window && state.mode != .fullscreen {
                    crosshairView(in: geo.size)
                        .allowsHitTesting(false)
                }

                // Window hover highlight
                if state.mode == .window, let win = state.hoveredWindow {
                    let local = state.localRect(fromAppKit: win.appKitFrame)
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(hex: "#2563EB").opacity(0.18))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color(hex: "#2563EB"), lineWidth: 2.5)
                            )
                            .frame(width: max(10, local.width), height: max(10, local.height))
                            .position(x: local.midX, y: local.midY)

                        HStack(spacing: 6) {
                            Image(systemName: "macwindow")
                            Text(win.title.isEmpty ? win.appName : "\(win.appName) — \(win.title)")
                                .lineLimit(1)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .liquidGlassSurface(in: Capsule(), tint: Color(hex: "#2563EB"))
                        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
                        .position(x: min(max(local.midX, 140), geo.size.width - 140), y: max(local.minY - 22, 34))
                    }
                    .allowsHitTesting(false)
                }

                // Active selection border, 8 handles, and inline Capture button
                if let rawRect = state.selectionRectLocal {
                    let rect = rawRect.standardized
                    if rect.width > 2 && rect.height > 2 {
                        selectionBoxView(rect: rect, screenSize: geo.size)
                    }
                }

                // Magnifier Loupe beside cursor
                if state.showMagnifier && state.mode != .window && state.mode != .fullscreen {
                    let offsetX: CGFloat = (state.cursorLocal.x + 170 > geo.size.width) ? -96 : 96
                    let offsetY: CGFloat = (state.cursorLocal.y + 180 > geo.size.height) ? -96 : 96
                    MagnifierLoupeView(
                        backdropImage: state.frozenBackdrop,
                        cursorPointInScreen: state.cursorLocal,
                        screenSize: geo.size,
                        scaleFactor: state.scaleFactor
                    )
                    .position(
                        x: min(max(state.cursorLocal.x + offsetX, 80), geo.size.width - 80),
                        y: min(max(state.cursorLocal.y + offsetY, 90), geo.size.height - 90)
                    )
                    .allowsHitTesting(false)
                }

                // Interactive drag / click background hit layer (placed behind floating HUD pills)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                state.cursorLocal = value.location
                                if state.mode == .window {
                                    state.updateHoveredWindow(at: value.location)
                                    return
                                }
                                if state.mode == .fullscreen { return }

                                if state.dragStartLocal == nil {
                                    state.dragStartLocal = value.startLocation
                                    state.isDragging = true
                                }
                                let start = state.dragStartLocal!
                                let rect = constrainedRect(from: start, to: value.location, aspect: state.aspectRatio.ratio)
                                state.selectionRectLocal = rect
                            }
                            .onEnded { value in
                                state.isDragging = false
                                defer { state.dragStartLocal = nil }

                                if state.mode == .fullscreen {
                                    onConfirmFullscreen()
                                    return
                                }
                                if state.mode == .window {
                                    state.updateHoveredWindow(at: value.location)
                                    if let win = state.hoveredWindow {
                                        onConfirmWindow(win)
                                    }
                                    return
                                }

                                // Immediate capture on drag-release for quick Area / OCR / Scrolling workflows,
                                // or keep adjustable box if tiny click
                                if let rect = state.selectionRectLocal?.standardized, rect.width >= 16, rect.height >= 16 {
                                    if state.mode == .area || state.mode == .ocr {
                                        onConfirmSelection()
                                    }
                                }
                            }
                    )

                // Compact dual Liquid Glass floating control pills (centered near bottom)
                VStack(spacing: 10) {
                    Spacer()
                    LiquidGlassContainer(spacing: 14) {
                        HStack(spacing: 12) {
                            primaryModePill
                            dimensionsAndRatioPill
                        }
                    }
                    .padding(.bottom, 42)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Compact Dual-Pill Floating HUD

    private var primaryModePill: some View {
        HStack(spacing: 4) {
            ForEach(CaptureMode.allCases) { mode in
                let isActive = state.mode == mode
                Button {
                    withAnimation(.spring(duration: 0.2)) {
                        state.mode = mode
                        if mode == .window {
                            state.updateHoveredWindow(at: state.cursorLocal)
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: mode.symbolName)
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 15, weight: isActive ? .semibold : .regular))
                        Text(mode.displayName)
                            .font(.system(size: 10, weight: isActive ? .semibold : .medium))
                    }
                    .foregroundColor(isActive ? .white : .primary)
                    .frame(minWidth: 50, minHeight: 42)
                    .padding(.horizontal, 8)
                    .background(isActive ? Color(hex: "#2563EB") : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Divider()
                .frame(height: 24)
                .padding(.horizontal, 4)

            // Freeze / Crosshair / Magnifier quick toggles
            hudToggleIcon(symbol: "snowflake", active: state.freezeScreen, help: "冻结屏幕 (F)") {
                state.freezeScreen.toggle()
            }
            hudToggleIcon(symbol: "plus", active: state.showCrosshair, help: "十字准星 (C)") {
                state.showCrosshair.toggle()
            }
            hudToggleIcon(symbol: "magnifyingglass", active: state.showMagnifier, help: "像素放大镜 (M)") {
                state.showMagnifier.toggle()
            }

            Button {
                onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .liquidGlassSurface(in: Circle(), clear: true, interactive: true)
            .padding(.leading, 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlassSurface(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
    }

    private var dimensionsAndRatioPill: some View {
        HStack(spacing: 10) {
            if state.mode == .window {
                Picker("", selection: $state.windowStyle) {
                    Text("透明背景").tag(WindowCaptureStyle.transparent)
                    Text("壁纸背景").tag(WindowCaptureStyle.withBackground)
                }
                .pickerStyle(.segmented)
                .frame(width: 156)

                Toggle("阴影", isOn: $state.windowShadow)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11, weight: .medium))
            } else {
                let w = Int(round(state.selectionRectLocal?.standardized.width ?? state.screenFrame.width))
                let h = Int(round(state.selectionRectLocal?.standardized.height ?? state.screenFrame.height))
                Text("\(w) × \(h)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))

                Divider()
                    .frame(height: 16)

                Menu {
                    ForEach(AspectRatioPreset.allCases) { preset in
                        Button(preset.displayName) {
                            state.aspectRatio = preset
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: state.aspectRatio == .free ? "lock.open" : "lock.fill")
                            .font(.system(size: 10))
                        Text(state.aspectRatio.displayName)
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                if state.lastSelection != nil {
                    Button {
                        state.restoreLastSelection()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassSurface(in: Circle(), clear: true, interactive: true)
                    .help("恢复上次选区 (R)")
                }

                if state.selectionRectLocal != nil || state.mode == .fullscreen || state.mode == .record || state.mode == .selfTimer {
                    Button(confirmButtonLabel) {
                        onConfirmSelection()
                    }
                    .controlSize(.small)
                    .liquidGlassButton(prominent: true, tint: state.mode == .record ? .red : Color(hex: "#2563EB"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .liquidGlassSurface(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
    }

    private var confirmButtonLabel: String {
        switch state.mode {
        case .record: return "开始录制"
        case .scrolling: return "开始长截图"
        case .ocr: return "识别文字"
        case .selfTimer: return "开始倒计时"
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
        .liquidGlassSurface(in: Circle(), clear: !active, interactive: true, tint: active ? Color(hex: "#2563EB") : nil)
        .help(help)
    }

    // MARK: - Selection & Crosshair Rendering

    private func dimmedCutoutLayer(in size: CGSize) -> some View {
        Canvas { context, canvasSize in
            var path = Path(CGRect(origin: .zero, size: canvasSize))
            if let rect = state.selectionRectLocal?.standardized, rect.width > 2, rect.height > 2 {
                path.addRect(rect)
            } else if state.mode == .window, let win = state.hoveredWindow {
                let local = state.localRect(fromAppKit: win.appKitFrame)
                path.addRoundedRect(in: local, cornerSize: CGSize(width: 10, height: 10))
            }
            context.fill(path, with: .color(.black.opacity(0.32)), style: FillStyle(eoFill: true))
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

    private func selectionBoxView(rect: CGRect, screenSize: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Color.white, lineWidth: 1.5)
                .background(Rectangle().stroke(Color(hex: "#2563EB"), style: StrokeStyle(lineWidth: 1, dash: [5, 3])))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)

            // 8 corner & edge handles
            ForEach(0..<8, id: \.self) { idx in
                let pt = handlePoint(index: idx, in: rect)
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color(hex: "#2563EB"), lineWidth: 1.5))
                    .position(pt)
                    .allowsHitTesting(false)
            }

            // Live dimension pill above selection box
            Text("\(Int(rect.width)) × \(Int(rect.height))")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .liquidGlassSurface(in: Capsule())
                .position(x: rect.midX, y: max(rect.minY - 16, 18))
                .allowsHitTesting(false)
        }
    }

    private func handlePoint(index: Int, in r: CGRect) -> CGPoint {
        switch index {
        case 0: return CGPoint(x: r.minX, y: r.minY)
        case 1: return CGPoint(x: r.midX, y: r.minY)
        case 2: return CGPoint(x: r.maxX, y: r.minY)
        case 3: return CGPoint(x: r.maxX, y: r.midY)
        case 4: return CGPoint(x: r.maxX, y: r.maxY)
        case 5: return CGPoint(x: r.midX, y: r.maxY)
        case 6: return CGPoint(x: r.minX, y: r.maxY)
        default: return CGPoint(x: r.minX, y: r.midY)
        }
    }

    private func constrainedRect(from start: CGPoint, to end: CGPoint, aspect: CGFloat?) -> CGRect {
        var dx = end.x - start.x
        var dy = end.y - start.y
        if let aspect {
            let absW = abs(dx)
            let absH = absW / aspect
            dy = (dy >= 0 ? 1 : -1) * absH
        }
        return CGRect(x: start.x, y: start.y, width: dx, height: dy).standardized
    }
}

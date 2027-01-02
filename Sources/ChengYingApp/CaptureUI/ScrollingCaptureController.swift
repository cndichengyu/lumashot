import AppKit
import ChengYingCore
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class ScrollingHUDState: ObservableObject {
    @Published var isCapturing = false
    @Published var autoScroll = true
    @Published var direction: ScrollDirection = .vertical
    @Published var frameCount = 0
    @Published var stitchedWidth = 0
    @Published var stitchedHeight = 0
    @Published var previewImage: NSImage?
    @Published var statusMessage = "请手动滚动页面或开启自动滚动"
}

/// Interactive Scrolling Capture HUD supporting BOTH Vertical & Horizontal scrolling,
/// Auto-Scroll (synthetic CGEvent scroll wheel increments) AND Manual Scroll with live stitched preview.
@MainActor
public final class ScrollingCaptureController {
    private var borderPanel: NonActivatingPanel?
    private var hudPanel: NonActivatingPanel?
    private var captureTimer: Timer?
    private var stitcher = ScrollingStitcher(direction: .vertical)
    private let hudState = ScrollingHUDState()
    private var targetAppKitRect: CGRect = .zero
    private var isTickRunning = false

    private let captureService: ScreenCaptureService
    private var onComplete: ((CGImage) -> Void)?
    private var onCancel: (() -> Void)?

    public init(captureService: ScreenCaptureService) {
        self.captureService = captureService
    }

    public func begin(
        appKitRect: CGRect,
        onComplete: @escaping (CGImage) -> Void,
        onCancel: @escaping () -> Void
    ) {
        cleanup()
        self.targetAppKitRect = appKitRect.standardized
        self.onComplete = onComplete
        self.onCancel = onCancel
        self.stitcher = ScrollingStitcher(direction: .vertical)
        self.hudState.isCapturing = false
        self.hudState.direction = .vertical
        self.hudState.frameCount = 0
        self.hudState.stitchedWidth = Int(appKitRect.width)
        self.hudState.stitchedHeight = Int(appKitRect.height)
        self.hudState.previewImage = nil
        self.hudState.statusMessage = "请将鼠标悬停在滚动区域内，点击开始"

        // Translucent dashed blue frame marking the scrolling capture area (click-through!)
        let frameRect = targetAppKitRect.insetBy(dx: -3, dy: -3)
        let border = NonActivatingPanel(
            contentRect: frameRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        border.level = .floating
        border.isOpaque = false
        border.backgroundColor = .clear
        border.ignoresMouseEvents = true
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        border.contentView = NSHostingView(rootView:
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color(hex: "#2563EB"), style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                .padding(1.5)
        )
        OverlayWindowRegistry.shared.register(border)
        border.orderFrontRegardless()
        self.borderPanel = border

        // Floating glassmorphic Scrolling Control HUD + Live Stitched Preview strip
        let hudW: CGFloat = 290
        let hudH: CGFloat = 310
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(targetAppKitRect) }) ?? NSScreen.main
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var hudX = targetAppKitRect.maxX + 16
        if hudX + hudW > screenFrame.maxX - 12 {
            hudX = max(screenFrame.minX + 12, targetAppKitRect.minX - hudW - 16)
        }
        let hudY = min(max(targetAppKitRect.midY - hudH * 0.5, screenFrame.minY + 20), screenFrame.maxY - hudH - 20)

        let hud = NonActivatingPanel(
            contentRect: NSRect(x: hudX, y: hudY, width: hudW, height: hudH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.level = .floating
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = true
        hud.isMovableByWindowBackground = true
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hud.contentView = LiquidGlassHosting.makePanelContent(
            rootView: ScrollingHUDView(
                state: hudState,
                onStart: { [weak self] in self?.startCapturing() },
                onDone: { [weak self] in self?.finishCapture() },
                onCancel: { [weak self] in
                    let cb = self?.onCancel
                    self?.cleanup()
                    cb?()
                }
            ),
            cornerRadius: 20,
            interactive: true
        )
        OverlayWindowRegistry.shared.register(hud)
        hud.orderFrontRegardless()
        self.hudPanel = hud
    }

    private func startCapturing() {
        stitcher = ScrollingStitcher(direction: hudState.direction)
        hudState.isCapturing = true
        hudState.statusMessage = hudState.autoScroll ? "正在自动滚动并拼接..." : "请平滑滚动页面..."

        // Capture initial frame immediately, then poll at ~6Hz
        captureTick(sendScroll: false)
        captureTimer?.invalidate()
        captureTimer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.captureTick(sendScroll: self.hudState.autoScroll)
            }
        }
    }

    private func captureTick(sendScroll: Bool) {
        guard !isTickRunning else { return }
        isTickRunning = true

        if sendScroll {
            dispatchSyntheticScroll()
        }

        let rect = targetAppKitRect
        let excluded = OverlayWindowRegistry.shared.excludedWindowIDs
        Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in self?.isTickRunning = false }
            }
            guard let self else { return }
            if sendScroll {
                try? await Task.sleep(nanoseconds: 90_000_000)
            }
            guard let frame = try? await captureService.captureArea(
                appKitRect: rect,
                excludingWindowIDs: excluded,
                showsCursor: false,
                retina2x: true
            ) else {
                return
            }

            await MainActor.run { [weak self] in
                guard let self, self.hudState.isCapturing else { return }
                let update = self.stitcher.append(frame: frame)
                self.hudState.frameCount = update.frameCount
                self.hudState.stitchedWidth = update.totalWidth
                self.hudState.stitchedHeight = update.totalHeight

                if update.didAdvance, let previewCG = self.stitcher.makeStitchedImage(),
                   let thumb = ImageExporter.makeThumbnail(from: previewCG, maxPixelDimension: 260) {
                    self.hudState.previewImage = NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
                }

                // Auto-stop when auto-scroll reaches bottom/end (6 consecutive stationary frames)
                if self.hudState.autoScroll && update.consecutiveStationaryFrames >= 6 && update.frameCount >= 2 {
                    self.hudState.statusMessage = "已到达滚动区域底部"
                    self.finishCapture()
                }
            }
        }
    }

    private func dispatchSyntheticScroll() {
        let primaryHeight = ScreenCaptureService.primaryDisplayHeight()
        let centerAppKit = CGPoint(x: targetAppKitRect.midX, y: targetAppKitRect.midY)
        let centerCG = CoordinateConverter.appKitToCG(point: centerAppKit, primaryDisplayHeight: primaryHeight)

        // Move pointer subtly into region so scroll event targets the scrollable view
        if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: centerCG, mouseButton: .left) {
            move.post(tap: .cghidEventTap)
        }

        let scrollAmount: Int32 = -5
        let event: CGEvent?
        if hudState.direction == .vertical {
            event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: scrollAmount, wheel2: 0, wheel3: 0)
        } else {
            event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: scrollAmount, wheel3: 0)
        }
        event?.location = centerCG
        event?.post(tap: .cghidEventTap)
    }

    private func finishCapture() {
        captureTimer?.invalidate()
        captureTimer = nil
        hudState.isCapturing = false
        let finalImage = stitcher.makeStitchedImage()
        let cb = onComplete
        let cancelCb = onCancel
        cleanup()
        if let finalImage {
            cb?(finalImage)
        } else {
            cancelCb?()
        }
    }

    public func cleanup() {
        captureTimer?.invalidate()
        captureTimer = nil
        stitcher.reset()
        hudState.previewImage = nil
        if let borderPanel {
            OverlayWindowRegistry.shared.unregister(borderPanel)
            LiquidGlassHosting.teardownContentView(of: borderPanel)
            borderPanel.orderOut(nil)
        }
        if let hudPanel {
            OverlayWindowRegistry.shared.unregister(hudPanel)
            LiquidGlassHosting.teardownContentView(of: hudPanel)
            hudPanel.orderOut(nil)
        }
        borderPanel = nil
        hudPanel = nil
        onComplete = nil
        onCancel = nil
        RenderMemoryPool.purgeCaches()
    }
}

private struct ScrollingHUDView: View {
    @ObservedObject var state: ScrollingHUDState
    let onStart: () -> Void
    let onDone: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "arrow.up.and.down.text.horizontal")
                    .foregroundColor(Color(hex: "#2563EB"))
                Text("滚动长截图")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Text("\(state.stitchedWidth) × \(state.stitchedHeight)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            if !state.isCapturing {
                Picker("滚动方向", selection: $state.direction) {
                    Text("纵向滚动").tag(ScrollDirection.vertical)
                    Text("横向滚动").tag(ScrollDirection.horizontal)
                }
                .pickerStyle(.segmented)

                Toggle("自动滚动", isOn: $state.autoScroll)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
            }

            // Live stitched preview window
            ZStack {
                Color.primary.opacity(0.06)
                if let preview = state.previewImage {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(6)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.text.viewfinder")
                            .font(.system(size: 24))
                            .foregroundColor(.secondary.opacity(0.55))
                        Text(state.statusMessage)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 155)
            .concentricClip(fallbackRadius: 12)

            LiquidGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button("取消") { onCancel() }
                        .controlSize(.small)
                        .liquidGlassButton()

                    Spacer()

                    if state.isCapturing {
                        Button("完成 (\(state.frameCount) 帧)") { onDone() }
                            .controlSize(.small)
                            .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
                    } else {
                        Button("开始捕获") { onStart() }
                            .controlSize(.small)
                            .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
                    }
                }
            }
        }
        .padding(14)
    }
}

import AppKit
@preconcurrency import AVFoundation
import ChengYingCore
import Foundation

/// Floating live Webcam Overlay bubble (Circle, Rounded Square, or Fullscreen) using AVCaptureVideoPreviewLayer.
/// Draggable, resizable, and toggleable during recording.
@MainActor
public final class WebcamOverlayController {
    private var panel: NonActivatingPanel?
    private var session: AVCaptureSession?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var currentShape: WebcamShape = .circle
    private var isFullscreen: Bool = false
    private var savedBubbleFrame: NSRect = .zero

    public init() {}

    public func show(
        deviceID: String?,
        shape: WebcamShape,
        position: WebcamPosition,
        diameter: CGFloat = 190
    ) {
        hide()
        currentShape = shape
        isFullscreen = (position == .fullscreen)

        let captureSession = AVCaptureSession()
        captureSession.sessionPreset = .medium
        let device: AVCaptureDevice?
        if let deviceID, let chosen = AVCaptureDevice(uniqueID: deviceID) {
            device = chosen
        } else {
            device = AVCaptureDevice.default(for: .video)
        }
        guard let camera = device,
              let input = try? AVCaptureDeviceInput(device: camera),
              captureSession.canAddInput(input) else {
            return
        }
        captureSession.addInput(input)

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let vis = screen.visibleFrame
        let margin: CGFloat = 28
        let rect: NSRect
        switch position {
        case .bottomLeft:
            rect = NSRect(x: vis.minX + margin, y: vis.minY + margin, width: diameter, height: diameter)
        case .bottomRight:
            rect = NSRect(x: vis.maxX - diameter - margin, y: vis.minY + margin, width: diameter, height: diameter)
        case .topLeft:
            rect = NSRect(x: vis.minX + margin, y: vis.maxY - diameter - margin, width: diameter, height: diameter)
        case .topRight:
            rect = NSRect(x: vis.maxX - diameter - margin, y: vis.maxY - diameter - margin, width: diameter, height: diameter)
        case .fullscreen:
            rect = vis.insetBy(dx: 40, dy: 40)
        }
        savedBubbleFrame = NSRect(x: vis.maxX - diameter - margin, y: vis.minY + margin, width: diameter, height: diameter)

        let panel = NonActivatingPanel(
            contentRect: rect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.aspectRatio = NSSize(width: 1, height: 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let container = WebcamContainerNSView(frame: NSRect(origin: .zero, size: rect.size))
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.layer?.cornerRadius = (shape == .circle && !isFullscreen) ? (diameter * 0.5) : 24
        container.layer?.borderWidth = 2.5
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        container.onDoubleClick = { [weak self] in
            self?.toggleFullscreen()
        }

        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspectFill
        layer.frame = container.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        container.layer?.addSublayer(layer)

        panel.contentView = container
        panel.orderFrontRegardless()

        self.panel = panel
        self.session = captureSession
        self.previewLayer = layer

        DispatchQueue.global(qos: .userInitiated).async {
            captureSession.startRunning()
        }
    }

    public func toggleFullscreen() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        isFullscreen.toggle()
        if isFullscreen {
            savedBubbleFrame = panel.frame
            let target = screen.visibleFrame.insetBy(dx: 48, dy: 48)
            panel.aspectRatio = NSSize(width: 0, height: 0)
            panel.setFrame(target, display: true, animate: true)
            panel.contentView?.layer?.cornerRadius = 22
        } else {
            panel.aspectRatio = NSSize(width: 1, height: 1)
            panel.setFrame(savedBubbleFrame, display: true, animate: true)
            panel.contentView?.layer?.cornerRadius = currentShape == .circle ? savedBubbleFrame.width * 0.5 : 22
        }
    }

    public func hide() {
        let cap = session
        session = nil
        previewLayer = nil
        panel?.orderOut(nil)
        panel = nil
        DispatchQueue.global(qos: .utility).async {
            cap?.stopRunning()
        }
    }
}

private final class WebcamContainerNSView: NSView {
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        if let sub = layer?.sublayers?.first {
            sub.frame = bounds
        }
    }
}

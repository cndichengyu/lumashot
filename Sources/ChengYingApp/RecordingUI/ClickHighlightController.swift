import AppKit
import ChengYingCore
import Foundation

/// Displays live animated mouse click highlight rings/ripples anywhere on screen during recording,
/// and forwards click telemetry coordinates to `ScreenRecorderEngine`.
@MainActor
public final class ClickHighlightController {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var activePanels: [NonActivatingPanel] = []
    private var isActive = false

    public var onClickCaptured: ((CGPoint, Bool) -> Void)?

    public init() {}

    deinit {
        if let g = globalMonitor { NSEvent.removeMonitor(g) }
        if let l = localMonitor { NSEvent.removeMonitor(l) }
    }

    public func start(
        showVisualHighlight: Bool,
        color: CodableColor,
        size: CGFloat,
        style: ClickHighlightStyle,
        animated: Bool
    ) {
        stop()
        isActive = true

        let handleEvent: (NSEvent) -> Void = { [weak self] event in
            guard let self, self.isActive else { return }
            let location = NSEvent.mouseLocation
            let isRight = (event.type == .rightMouseDown)
            self.onClickCaptured?(location, isRight)
            if showVisualHighlight {
                self.spawnRipple(at: location, color: color, size: size, style: style, animated: animated)
            }
        }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            Task { @MainActor in handleEvent(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            handleEvent(event)
            return event
        }
    }

    public func stop() {
        isActive = false
        if let g = globalMonitor { NSEvent.removeMonitor(g); globalMonitor = nil }
        if let l = localMonitor { NSEvent.removeMonitor(l); localMonitor = nil }
        for p in activePanels { p.orderOut(nil) }
        activePanels.removeAll()
    }

    private func spawnRipple(
        at point: CGPoint,
        color: CodableColor,
        size: CGFloat,
        style: ClickHighlightStyle,
        animated: Bool
    ) {
        let canvasSide = max(size * 2.4, 72)
        let rect = NSRect(
            x: point.x - canvasSide * 0.5,
            y: point.y - canvasSide * 0.5,
            width: canvasSide,
            height: canvasSide
        )
        let panel = NonActivatingPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ClickRippleNSView(
            frame: NSRect(origin: .zero, size: rect.size),
            color: color.nsColor,
            diameter: size,
            style: style
        )
        panel.contentView = view
        panel.orderFrontRegardless()
        activePanels.append(panel)

        if animated {
            view.animateRipple()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
            panel.orderOut(nil)
            self?.activePanels.removeAll(where: { $0 === panel })
        }
    }
}

private final class ClickRippleNSView: NSView {
    private let ringLayer = CAShapeLayer()
    private let diameter: CGFloat

    init(frame: NSRect, color: NSColor, diameter: CGFloat, style: ClickHighlightStyle) {
        self.diameter = diameter
        super.init(frame: frame)
        wantsLayer = true

        let insetRect = NSRect(
            x: (frame.width - diameter) * 0.5,
            y: (frame.height - diameter) * 0.5,
            width: diameter,
            height: diameter
        )
        ringLayer.frame = bounds
        ringLayer.path = CGPath(ellipseIn: insetRect, transform: nil)
        ringLayer.strokeColor = color.withAlphaComponent(0.92).cgColor
        ringLayer.lineWidth = 3.2
        ringLayer.fillColor = (style == .filled ? color.withAlphaComponent(0.32) : NSColor.clear).cgColor
        layer?.addSublayer(ringLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    func animateRipple() {
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.65
        scale.toValue = 1.65

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.95
        opacity.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [scale, opacity]
        group.duration = 0.40
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        ringLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        ringLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        ringLayer.add(group, forKey: "ripple")
    }
}

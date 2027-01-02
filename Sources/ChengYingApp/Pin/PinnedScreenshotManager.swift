import AppKit
import ChengYingCore
import CoreGraphics
import Foundation
import SwiftUI

public enum PinClipboardResult {
    case pinnedImage
    case pinnedColor(String)
    case pinnedText
    case empty
}

/// Manages unobstructed, always-on-top desktop pinned windows with:
/// - Exact-coordinate in-place pinning (zero center-screen jump)
/// - Smooth scroll-wheel zoom (10%–500%) & Cmd/Option + scroll opacity (15%–100%)
/// - Double-click / middle-click / Esc instant close
/// - Full native right-click context menu (Copy, OCR, Annotate, Save, 1:1, Rotate ±90°, Flip H/V, Opacity, Click-Through Lock)
/// - Clipboard pinning for Images, `#HEX` / `RGB(...)` Color Swatch Cards, and Plain Text Note Cards
@MainActor
public final class PinnedScreenshotManager {
    private final class PinnedEntry {
        let id: UUID
        var image: CGImage
        var title: String
        var zoomScale: CGFloat = 1.0
        var basePointSize: NSSize
        var opacity: Double = 1.0
        var isLocked: Bool = false
        let panel: NonActivatingPanel
        let canvasView: PinnedCanvasNSView
        var unlockPill: NonActivatingPanel?

        init(id: UUID, image: CGImage, title: String, basePointSize: NSSize, panel: NonActivatingPanel, canvasView: PinnedCanvasNSView) {
            self.id = id
            self.image = image
            self.title = title
            self.basePointSize = basePointSize
            self.panel = panel
            self.canvasView = canvasView
        }
    }

    private var entries: [UUID: PinnedEntry] = [:]
    private var keyMonitor: Any?

    public var onAnnotatePinned: ((CGImage, String) -> Void)?
    public var onOCRPinned: ((CGImage) -> Void)?
    public var onSavePinned: ((CGImage, String) -> Void)?
    public var onToast: ((String) -> Void)?
    public var onStateChanged: (() -> Void)?

    public var hasLockedWindows: Bool {
        entries.values.contains(where: { $0.isLocked })
    }

    public init() {
        installKeyMonitor()
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    // MARK: - Pin Image (Exact Position or Near Cursor)

    public func pin(image: CGImage, title: String, atAppKitRect: CGRect? = nil) {
        let id = UUID()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let backingScale = max(screen.backingScaleFactor, 1.0)

        let initialRect: NSRect
        let baseSize: NSSize

        if let exact = atAppKitRect, exact.width >= 16, exact.height >= 16 {
            initialRect = exact
            baseSize = exact.size
        } else {
            let naturalW = CGFloat(image.width) / backingScale
            let naturalH = CGFloat(image.height) / backingScale
            let maxW = screen.visibleFrame.width * 0.68
            let maxH = screen.visibleFrame.height * 0.68
            let fitScale = min(1.0, min(maxW / max(naturalW, 1), maxH / max(naturalH, 1)))
            let w = max(60, naturalW * fitScale)
            let h = max(44, naturalH * fitScale)
            baseSize = NSSize(width: w, height: h)

            var originX = mouse.x - w * 0.5
            var originY = mouse.y - h * 0.5
            originX = min(max(originX, screen.visibleFrame.minX + 12), screen.visibleFrame.maxX - w - 12)
            originY = min(max(originY, screen.visibleFrame.minY + 12), screen.visibleFrame.maxY - h - 12)
            initialRect = NSRect(x: originX, y: originY, width: w, height: h)
        }

        let panel = NonActivatingPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowKeyFocus = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false // handled cleanly by PinnedCanvasNSView so double-click works reliably
        panel.aspectRatio = baseSize
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let canvas = PinnedCanvasNSView(frame: NSRect(origin: .zero, size: initialRect.size), image: image)
        canvas.autoresizingMask = [.width, .height]

        let entry = PinnedEntry(
            id: id,
            image: image,
            title: title,
            basePointSize: baseSize,
            panel: panel,
            canvasView: canvas
        )

        canvas.onScrollZoom = { [weak self] delta in
            self?.adjustZoom(id: id, factorDelta: delta)
        }
        canvas.onScrollOpacity = { [weak self] delta in
            self?.adjustOpacity(id: id, delta: delta)
        }
        canvas.onDoubleClickClose = { [weak self] in
            self?.close(id: id)
        }
        canvas.onRequestContextMenu = { [weak self] in
            self?.buildContextMenu(for: id)
        }

        panel.contentView = canvas
        panel.orderFrontRegardless()

        entries[id] = entry
        onStateChanged?()
    }

    // MARK: - Pin Anything from Clipboard (Image / Color Card / Text Card)

    @discardableResult
    public func pinFromClipboard() -> PinClipboardResult {
        let pb = NSPasteboard.general

        // 1. Image on clipboard
        if let img = NSImage(pasteboard: pb),
           let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            pin(image: cg, title: "剪贴板贴图")
            return .pinnedImage
        }

        // 2. Color code or Plain Text on clipboard
        if let rawText = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawText.isEmpty {
            if let parsedColor = parseColorString(rawText),
               let swatchCG = renderColorCard(color: parsedColor, label: rawText) {
                pin(image: swatchCG, title: "色卡 \(parsedColor.hexString)")
                return .pinnedColor(parsedColor.hexString)
            }
            if let textCG = renderTextCard(text: rawText) {
                pin(image: textCG, title: "文字贴图")
                return .pinnedText
            }
        }

        return .empty
    }

    // MARK: - Zoom, Opacity, Transform & Lock Operations

    private func adjustZoom(id: UUID, factorDelta: CGFloat) {
        guard let entry = entries[id], !entry.isLocked else { return }
        let nextZoom = min(max(entry.zoomScale * (1.0 + factorDelta), 0.15), 5.0)
        applyZoom(entry: entry, zoom: nextZoom)
    }

    private func applyZoom(entry: PinnedEntry, zoom: CGFloat) {
        entry.zoomScale = zoom
        let newW = max(44, entry.basePointSize.width * zoom)
        let newH = max(32, entry.basePointSize.height * zoom)
        let cur = entry.panel.frame
        let newFrame = NSRect(
            x: cur.midX - newW * 0.5,
            y: cur.midY - newH * 0.5,
            width: newW,
            height: newH
        )
        entry.panel.setFrame(newFrame, display: true, animate: false)
        entry.canvasView.flashHUD("\(Int(round(zoom * 100)))%")
    }

    private func adjustOpacity(id: UUID, delta: Double) {
        guard let entry = entries[id], !entry.isLocked else { return }
        let next = min(max(entry.opacity + delta, 0.15), 1.0)
        setOpacity(id: id, value: next)
    }

    private func setOpacity(id: UUID, value: Double) {
        guard let entry = entries[id] else { return }
        entry.opacity = min(max(value, 0.15), 1.0)
        entry.panel.alphaValue = CGFloat(entry.opacity)
        entry.canvasView.flashHUD("透明度 \(Int(round(entry.opacity * 100)))%")
    }

    private func resetToActualSize(id: UUID) {
        guard let entry = entries[id] else { return }
        let scale = max(entry.panel.screen?.backingScaleFactor ?? 2.0, 1.0)
        entry.basePointSize = NSSize(
            width: max(44, CGFloat(entry.image.width) / scale),
            height: max(32, CGFloat(entry.image.height) / scale)
        )
        entry.panel.aspectRatio = entry.basePointSize
        entry.opacity = 1.0
        entry.panel.alphaValue = 1.0
        applyZoom(entry: entry, zoom: 1.0)
    }

    private func transformImage(id: UUID, rotationSteps: Int = 0, flipH: Bool = false, flipV: Bool = false) {
        guard let entry = entries[id] else { return }
        let t = ImageTransform(rotation90Steps: rotationSteps, flipHorizontal: flipH, flipVertical: flipV)
        guard let transformed = AnnotationRenderer.applyCropAndTransform(to: entry.image, cropRect: nil, transform: t) else { return }
        entry.image = transformed
        entry.canvasView.updateImage(transformed)

        if rotationSteps % 2 != 0 {
            entry.basePointSize = NSSize(width: entry.basePointSize.height, height: entry.basePointSize.width)
            entry.panel.aspectRatio = entry.basePointSize
            let cur = entry.panel.frame
            let newW = cur.height
            let newH = cur.width
            entry.panel.setFrame(
                NSRect(x: cur.midX - newW * 0.5, y: cur.midY - newH * 0.5, width: newW, height: newH),
                display: true,
                animate: false
            )
        }
        entry.canvasView.flashHUD(rotationSteps != 0 ? "已旋转" : "已翻转")
    }

    private func copyPinned(id: UUID) {
        guard let entry = entries[id] else { return }
        ImageExporter.copyToPasteboard(image: entry.image)
        entry.canvasView.flashHUD("已复制")
        onToast?("已复制贴图到剪贴板")
    }

    public func toggleLock(id: UUID) {
        guard let entry = entries[id] else { return }
        entry.isLocked.toggle()
        entry.panel.ignoresMouseEvents = entry.isLocked
        entry.canvasView.setLocked(entry.isLocked)

        if entry.isLocked {
            let frame = entry.panel.frame
            let pill = NonActivatingPanel(
                contentRect: NSRect(x: frame.maxX - 34, y: frame.maxY - 34, width: 28, height: 28),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            pill.level = .statusBar
            pill.isOpaque = false
            pill.backgroundColor = .clear
            pill.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            pill.contentView = NSHostingView(rootView:
                Button { [weak self] in
                    self?.toggleLock(id: id)
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .liquidGlassSurface(in: Circle(), interactive: true, tint: Color(hex: "#007AFF"))
                .help("点击解锁置顶贴图")
            )
            pill.orderFrontRegardless()
            entry.unlockPill = pill
        } else {
            if let pill = entry.unlockPill {
                LiquidGlassHosting.teardownContentView(of: pill)
                pill.orderOut(nil)
            }
            entry.unlockPill = nil
        }

        onStateChanged?()
    }

    public func unlockAll() {
        for id in Array(entries.keys) {
            if entries[id]?.isLocked == true {
                toggleLock(id: id)
            }
        }
    }

    public func close(id: UUID) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        if let pill = entry.unlockPill {
            LiquidGlassHosting.teardownContentView(of: pill)
            pill.orderOut(nil)
        }
        LiquidGlassHosting.teardownContentView(of: entry.panel)
        entry.panel.orderOut(nil)
        RenderMemoryPool.purgeCaches()
        onStateChanged?()
    }

    public func closeAll() {
        for id in Array(entries.keys) {
            close(id: id)
        }
    }

    // MARK: - Native Right-Click Context Menu

    private func buildContextMenu(for id: UUID) -> NSMenu {
        let menu = NSMenu()
        guard let entry = entries[id] else { return menu }

        menu.addItem(makeActionItem("复制图片", symbol: "doc.on.doc", key: "c") { [weak self] in self?.copyPinned(id: id) })
        menu.addItem(makeActionItem("识别文字 (OCR)", symbol: "text.viewfinder") { [weak self] in
            guard let img = self?.entries[id]?.image else { return }
            self?.onOCRPinned?(img)
        })
        menu.addItem(makeActionItem("标注与美化…", symbol: "pencil") { [weak self] in
            guard let e = self?.entries[id] else { return }
            self?.onAnnotatePinned?(e.image, e.title)
        })
        menu.addItem(makeActionItem("另存为…", symbol: "square.and.arrow.down", key: "s") { [weak self] in
            guard let e = self?.entries[id] else { return }
            self?.onSavePinned?(e.image, e.title)
        })
        menu.addItem(.separator())

        menu.addItem(makeActionItem("恢复 1:1 原始尺寸 (0)", symbol: "1.magnifyingglass") { [weak self] in self?.resetToActualSize(id: id) })
        menu.addItem(makeActionItem("向右旋转 90° (1)", symbol: "rotate.right") { [weak self] in self?.transformImage(id: id, rotationSteps: 1) })
        menu.addItem(makeActionItem("向左旋转 90° (2)", symbol: "rotate.left") { [weak self] in self?.transformImage(id: id, rotationSteps: 3) })
        menu.addItem(makeActionItem("水平翻转 (3)", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") { [weak self] in self?.transformImage(id: id, flipH: true) })
        menu.addItem(makeActionItem("垂直翻转 (4)", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down") { [weak self] in self?.transformImage(id: id, flipV: true) })

        let opacityItem = NSMenuItem(title: "透明度 (\(Int(round(entry.opacity * 100)))%)", action: nil, keyEquivalent: "")
        opacityItem.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        let opacitySub = NSMenu()
        for pct in [100, 85, 70, 50, 30] {
            let sub = makeActionItem("\(pct)%", symbol: nil) { [weak self] in
                self?.setOpacity(id: id, value: Double(pct) / 100.0)
            }
            if abs(Int(round(entry.opacity * 100)) - pct) < 5 { sub.state = .on }
            opacitySub.addItem(sub)
        }
        opacityItem.submenu = opacitySub
        menu.addItem(opacityItem)

        let lockItem = makeActionItem(entry.isLocked ? "解除鼠标穿透" : "鼠标穿透锁定", symbol: "lock.fill") { [weak self] in
            self?.toggleLock(id: id)
        }
        menu.addItem(lockItem)

        menu.addItem(.separator())
        menu.addItem(makeActionItem("关闭贴图 (双击 / Esc)", symbol: "xmark") { [weak self] in self?.close(id: id) })
        if entries.count > 1 {
            menu.addItem(makeActionItem("关闭全部贴图 (\(entries.count))", symbol: "xmark.circle") { [weak self] in self?.closeAll() })
        }
        return menu
    }

    private func makeActionItem(_ title: String, symbol: String?, key: String = "", handler: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, keyEquivalent: key, handler: handler)
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            img.isTemplate = true
            item.image = img
        }
        return item
    }

    // MARK: - Focused Pinned Window Keyboard Shortcuts

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let keyWin = NSApp.keyWindow,
                  let entry = self.entries.values.first(where: { $0.panel === keyWin && !$0.isLocked }) else {
                return event
            }

            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

            if mods.contains(.command) {
                if chars == "c" {
                    self.copyPinned(id: entry.id)
                    return nil
                }
                if chars == "s" {
                    self.onSavePinned?(entry.image, entry.title)
                    return nil
                }
            }

            let step: CGFloat = mods.contains(.shift) ? 10 : 1
            var origin = entry.panel.frame.origin

            switch event.keyCode {
            case 123: origin.x -= step; entry.panel.setFrameOrigin(origin); return nil
            case 124: origin.x += step; entry.panel.setFrameOrigin(origin); return nil
            case 125: origin.y -= step; entry.panel.setFrameOrigin(origin); return nil
            case 126: origin.y += step; entry.panel.setFrameOrigin(origin); return nil
            case 53: self.close(id: entry.id); return nil // Esc
            default:
                switch chars {
                case "w": origin.y += step; entry.panel.setFrameOrigin(origin); return nil
                case "s": origin.y -= step; entry.panel.setFrameOrigin(origin); return nil
                case "a": origin.x -= step; entry.panel.setFrameOrigin(origin); return nil
                case "d": origin.x += step; entry.panel.setFrameOrigin(origin); return nil
                case "0": self.resetToActualSize(id: entry.id); return nil
                case "+", "=": self.adjustZoom(id: entry.id, factorDelta: 0.1); return nil
                case "-": self.adjustZoom(id: entry.id, factorDelta: -0.1); return nil
                case "1": self.transformImage(id: entry.id, rotationSteps: 1); return nil
                case "2": self.transformImage(id: entry.id, rotationSteps: 3); return nil
                case "3": self.transformImage(id: entry.id, flipH: true); return nil
                case "4": self.transformImage(id: entry.id, flipV: true); return nil
                default: return event
                }
            }
        }
    }

    // MARK: - Clipboard Color & Text Card Renderers

    private func parseColorString(_ raw: String) -> CodableColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") && (trimmed.count == 7 || trimmed.count == 9) {
            let hexPart = trimmed.dropFirst()
            if hexPart.allSatisfy({ $0.isHexDigit }) {
                return CodableColor(hex: trimmed)
            }
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("rgb(") && lower.hasSuffix(")") {
            let inner = lower.dropFirst(4).dropLast()
            let parts = inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 3, parts.allSatisfy({ (0...255).contains($0) }) {
                return CodableColor(red: Double(parts[0]) / 255.0, green: Double(parts[1]) / 255.0, blue: Double(parts[2]) / 255.0)
            }
        }
        return nil
    }

    private func renderColorCard(color: CodableColor, label: String) -> CGImage? {
        let scale: CGFloat = 2.0
        let ptW: CGFloat = 220
        let ptH: CGFloat = 112
        let w = Int(ptW * scale)
        let h = Int(ptH * scale)
        let img = NSImage(size: NSSize(width: ptW, height: ptH))
        img.lockFocus()
        defer { img.unlockFocus() }

        NSColor(calibratedWhite: 0.12, alpha: 0.96).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: ptW, height: ptH), xRadius: 12, yRadius: 12).fill()

        NSColor(calibratedRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 8, y: 42, width: ptW - 16, height: ptH - 50), xRadius: 8, yRadius: 8).fill()

        let rgbStr = "RGB(\(Int(round(color.red * 255))), \(Int(round(color.green * 255))), \(Int(round(color.blue * 255))))"
        (color.hexString as NSString).draw(at: NSPoint(x: 12, y: 20), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold),
            .foregroundColor: NSColor.white
        ])
        (rgbStr as NSString).draw(at: NSPoint(x: 12, y: 6), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.72)
        ])

        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        _ = (w, h)
        return rep.cgImage
    }

    private func renderTextCard(text: String) -> CGImage? {
        let maxW: CGFloat = 420
        let pad: CGFloat = 16
        let font = NSFont.systemFont(ofSize: 14, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white.withAlphaComponent(0.94)
        ]
        let clipped = String(text.prefix(1200))
        let bounding = (clipped as NSString).boundingRect(
            with: NSSize(width: maxW - pad * 2, height: 640),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let cardW = min(maxW, max(160, ceil(bounding.width) + pad * 2 + 4))
        let cardH = min(680, max(54, ceil(bounding.height) + pad * 2 + 4))

        let img = NSImage(size: NSSize(width: cardW, height: cardH))
        img.lockFocus()
        defer { img.unlockFocus() }

        NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.96).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: cardW, height: cardH), xRadius: 12, yRadius: 12).fill()

        let drawRect = NSRect(x: pad, y: pad, width: cardW - pad * 2, height: cardH - pad * 2)
        (clipped as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)

        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.cgImage
    }
}

// MARK: - Closure NSMenuItem Helper

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: keyEquivalent)
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func invoke() { handler() }
}

// MARK: - Unobstructed Native AppKit Pinned Canvas View

private final class PinnedCanvasNSView: NSView {
    private var cgImage: CGImage
    private var isHovered: Bool = false
    private var isLocked: Bool = false
    private var trackingArea: NSTrackingArea?
    private let hudLabel: NSTextField
    private var hudHideTask: DispatchWorkItem?

    var onScrollZoom: ((CGFloat) -> Void)?
    var onScrollOpacity: ((Double) -> Void)?
    var onDoubleClickClose: (() -> Void)?
    var onRequestContextMenu: (() -> NSMenu?)?

    init(frame frameRect: NSRect, image: CGImage) {
        self.cgImage = image
        self.hudLabel = NSTextField(labelWithString: "")
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true

        hudLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        hudLabel.textColor = .white
        hudLabel.alignment = .center
        hudLabel.drawsBackground = true
        hudLabel.backgroundColor = NSColor.black.withAlphaComponent(0.75)
        hudLabel.wantsLayer = true
        hudLabel.layer?.cornerRadius = 11
        hudLabel.layer?.masksToBounds = true
        hudLabel.alphaValue = 0
        addSubview(hudLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateImage(_ newImage: CGImage) {
        cgImage = newImage
        needsDisplay = true
    }

    func setLocked(_ locked: Bool) {
        isLocked = locked
        needsDisplay = true
    }

    func flashHUD(_ text: String) {
        hudHideTask?.cancel()
        hudLabel.stringValue = "  \(text)  "
        hudLabel.sizeToFit()
        let w = max(56, hudLabel.frame.width + 10)
        let h: CGFloat = 24
        hudLabel.frame = NSRect(x: (bounds.width - w) * 0.5, y: (bounds.height - h) * 0.5, width: w, height: h)
        hudLabel.alphaValue = 1.0

        let task = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                self?.hudLabel.animator().alphaValue = 0
            }
        }
        hudHideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.72, execute: task)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: bounds)

        if isLocked {
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(bounds.insetBy(dx: 1.5, dy: 1.5))
        } else if isHovered {
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(bounds.insetBy(dx: 1, dy: 1))
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        if event.clickCount == 2 {
            onDoubleClickClose?()
            return
        }
        window?.performDrag(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        // Middle-click closes pinned window immediately
        if event.buttonNumber == 2 {
            onDoubleClickClose?()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.004 : event.scrollingDeltaY * 0.06
        guard abs(dy) > 0.0005 else { return }
        let mods = event.modifierFlags
        if mods.contains(.command) || mods.contains(.option) || mods.contains(.control) {
            onScrollOpacity?(Double(dy))
        } else {
            onScrollZoom?(dy)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onRequestContextMenu?()
    }
}

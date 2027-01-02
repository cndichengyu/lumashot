import AppKit
import ChengYingCore
import SwiftUI
import UniformTypeIdentifiers

public struct QuickAccessCallbacks {
    public var onCopy: (CaptureItem) -> Void
    public var onSave: (CaptureItem) -> Void
    public var onAnnotate: (CaptureItem) -> Void
    public var onPin: (CaptureItem) -> Void
    public var onOCR: (CaptureItem) -> Void
    public var onCloudUpload: (CaptureItem) -> Void
    public var onDismiss: (UUID) -> Void
}

/// Manages corner floating preview cards floating thumbnail cards in the screen corner
/// with real native NSDraggingSource / NSFilePromiseProvider drag-and-drop, swipe-to-dismiss,
/// auto-close timer (pauses on hover), Restore Recently Closed stack, and Temporarily Hide Overlays.
@MainActor
public final class QuickAccessOverlayManager {
    private struct ActiveCard {
        let item: CaptureItem
        let panel: NonActivatingPanel
        var closeTimer: Timer?
    }

    private var cards: [ActiveCard] = []
    private var recentlyClosedStack: [CaptureItem] = []
    public private(set) var areOverlaysTemporarilyHidden = false
    private let settingsStore: SettingsStore
    private let callbacks: QuickAccessCallbacks

    public var hasRecentlyClosed: Bool { !recentlyClosedStack.isEmpty }

    public init(settingsStore: SettingsStore, callbacks: QuickAccessCallbacks) {
        self.settingsStore = settingsStore
        self.callbacks = callbacks
    }

    public func present(item: CaptureItem) {
        // Remove duplicate card if updating an existing capture item
        if let existingIdx = cards.firstIndex(where: { $0.item.id == item.id }) {
            let old = cards.remove(at: existingIdx)
            old.closeTimer?.invalidate()
            OverlayWindowRegistry.shared.unregister(old.panel)
            LiquidGlassHosting.teardownContentView(of: old.panel)
            old.panel.orderOut(nil)
        }

        let settings = settingsStore.settings
        let cardWidth = settings.overlaySize.cardWidth
        let cardHeight: CGFloat = cardWidth * 0.72 + 54

        let panel = NonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: cardWidth, height: cardHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let rootView = QuickAccessCardView(
            item: item,
            showFileInfo: settings.overlayShowFileInfo,
            swipeEnabled: settings.overlaySwipeToDismiss,
            onCopy: { [weak self] in self?.callbacks.onCopy(item) },
            onSave: { [weak self] in self?.callbacks.onSave(item) },
            onAnnotate: { [weak self] in self?.callbacks.onAnnotate(item) },
            onPin: { [weak self] in
                self?.callbacks.onPin(item)
                self?.dismiss(id: item.id, pushToHistory: false)
            },
            onOCR: { [weak self] in self?.callbacks.onOCR(item) },
            onCloud: { [weak self] in self?.callbacks.onCloudUpload(item) },
            onClose: { [weak self] in self?.dismiss(id: item.id, pushToHistory: true) },
            onHoverChanged: { [weak self] hovering in
                self?.handleHoverChanged(id: item.id, hovering: hovering)
            }
        )

        panel.contentView = LiquidGlassHosting.makePanelContent(
            rootView: rootView,
            cornerRadius: 18,
            interactive: true
        )
        OverlayWindowRegistry.shared.register(panel)

        var card = ActiveCard(item: item, panel: panel, closeTimer: nil)
        if settings.overlayAutoCloseSeconds > 0 {
            card.closeTimer = makeAutoCloseTimer(for: item.id, seconds: settings.overlayAutoCloseSeconds)
        }

        cards.insert(card, at: 0)
        // Limit visible stack to 5 cards cleanly
        while cards.count > 5 {
            let overflow = cards.removeLast()
            overflow.closeTimer?.invalidate()
            OverlayWindowRegistry.shared.unregister(overflow.panel)
            LiquidGlassHosting.teardownContentView(of: overflow.panel)
            overflow.panel.orderOut(nil)
            recentlyClosedStack.append(overflow.item)
        }

        layoutCards(animated: true)
        if !areOverlaysTemporarilyHidden {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    public func dismiss(id: UUID, pushToHistory: Bool) {
        guard let idx = cards.firstIndex(where: { $0.item.id == id }) else { return }
        let removed = cards.remove(at: idx)
        removed.closeTimer?.invalidate()
        OverlayWindowRegistry.shared.unregister(removed.panel)
        if pushToHistory {
            recentlyClosedStack.append(removed.item)
            if recentlyClosedStack.count > 20 {
                recentlyClosedStack.removeFirst()
            }
        }

        let panel = removed.panel
        let corner = settingsStore.settings.overlayCorner
        let slideDX: CGFloat = (corner == .bottomLeft || corner == .topLeft) ? -48 : 48
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
            panel.animator().setFrameOrigin(NSPoint(x: panel.frame.origin.x + slideDX, y: panel.frame.origin.y))
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
                LiquidGlassHosting.teardownContentView(of: panel)
            }
        })

        layoutCards(animated: true)
        callbacks.onDismiss(id)
    }

    public func restoreRecentlyClosed() -> Bool {
        guard let item = recentlyClosedStack.popLast() else { return false }
        present(item: item)
        return true
    }

    public func toggleTemporarilyHide() -> Bool {
        areOverlaysTemporarilyHidden.toggle()
        for card in cards {
            if areOverlaysTemporarilyHidden {
                card.panel.orderOut(nil)
            } else {
                card.panel.orderFrontRegardless()
            }
        }
        return areOverlaysTemporarilyHidden
    }

    private func handleHoverChanged(id: UUID, hovering: Bool) {
        guard let idx = cards.firstIndex(where: { $0.item.id == id }) else { return }
        cards[idx].closeTimer?.invalidate()
        cards[idx].closeTimer = nil
        let seconds = settingsStore.settings.overlayAutoCloseSeconds
        if !hovering && seconds > 0 {
            cards[idx].closeTimer = makeAutoCloseTimer(for: id, seconds: seconds)
        }
    }

    private func makeAutoCloseTimer(for id: UUID, seconds: Int) -> Timer {
        Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds), repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismiss(id: id, pushToHistory: true)
            }
        }
    }

    private func layoutCards(animated: Bool) {
        let settings = settingsStore.settings
        let screen: NSScreen
        if settings.overlayOnCursorDisplay {
            let mouse = NSEvent.mouseLocation
            screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens[0]
        } else {
            screen = NSScreen.main ?? NSScreen.screens[0]
        }

        let visible = screen.visibleFrame
        let margin: CGFloat = 18
        let spacing: CGFloat = 12

        var cumulativeY: CGFloat = 0
        for card in cards {
            let size = card.panel.frame.size
            let x: CGFloat
            let y: CGFloat
            switch settings.overlayCorner {
            case .bottomLeft:
                x = visible.minX + margin
                y = visible.minY + margin + cumulativeY
            case .bottomRight:
                x = visible.maxX - margin - size.width
                y = visible.minY + margin + cumulativeY
            case .topLeft:
                x = visible.minX + margin
                y = visible.maxY - margin - size.height - cumulativeY
            case .topRight:
                x = visible.maxX - margin - size.width
                y = visible.maxY - margin - size.height - cumulativeY
            }
            cumulativeY += size.height + spacing
            let targetFrame = NSRect(origin: NSPoint(x: x, y: y), size: size)
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    card.panel.animator().setFrame(targetFrame, display: true)
                }
            } else {
                card.panel.setFrame(targetFrame, display: true)
            }
        }
    }
}

// MARK: - Native NSDraggingSource Thumbnail View

/// Genuine AppKit NSView implementing NSDraggingSource + NSFilePromiseProvider + swipe gesture
/// so users can drag any floating preview capture straight into Slack, Mail, Figma, Finder, or the built-in annotation editor.
final class DraggableCaptureThumbnailNSView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var item: CaptureItem
    var swipeEnabled: Bool
    var onSwipeDismiss: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private var previewImage: NSImage?
    private var mouseDownLocation: NSPoint = .zero
    private var didStartDrag = false
    private var swipeAccumX: CGFloat = 0

    init(item: CaptureItem, swipeEnabled: Bool) {
        self.item = item
        self.swipeEnabled = swipeEnabled
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        loadPreview()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func loadPreview() {
        if let thumbPath = item.thumbnailPath,
           let img = BoundedThumbnailCache.shared.thumbnail(forPath: thumbPath, maxPixelSize: 560) {
            previewImage = img
        } else if let img = BoundedThumbnailCache.shared.thumbnail(forPath: item.filePath, maxPixelSize: 560) {
            previewImage = img
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.08, alpha: 1.0).setFill()
        bounds.fill()
        guard let img = previewImage else { return }
        let imgSize = img.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }
        let scale = min(bounds.width / imgSize.width, bounds.height / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = NSRect(
            x: (bounds.width - drawW) * 0.5,
            y: (bounds.height - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDrag = false
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag else { return }
        let current = convert(event.locationInWindow, from: nil)
        if hypot(current.x - mouseDownLocation.x, current.y - mouseDownLocation.y) < 5 {
            return
        }
        didStartDrag = true

        let fileURL = item.fileURL
        let utType = UTType(filenameExtension: fileURL.pathExtension) ?? .png
        let provider = NSFilePromiseProvider(fileType: utType.identifier, delegate: self)
        provider.userInfo = fileURL

        let dragItem = NSDraggingItem(pasteboardWriter: provider)
        let previewSize = NSSize(width: min(bounds.width, 180), height: min(bounds.height, 130))
        dragItem.setDraggingFrame(NSRect(origin: NSPoint(x: current.x - previewSize.width * 0.5, y: current.y - previewSize.height * 0.5), size: previewSize), contents: previewImage)

        // Also attach direct file URL item so drop targets reading NSURL work seamlessly
        let urlItem = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        urlItem.setDraggingFrame(dragItem.draggingFrame, contents: previewImage)

        beginDraggingSession(with: [urlItem, dragItem], event: event, source: self)
    }

    override func scrollWheel(with event: NSEvent) {
        guard swipeEnabled else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began {
            swipeAccumX = 0
        }
        swipeAccumX += event.scrollingDeltaX
        if abs(swipeAccumX) > 65 {
            swipeAccumX = 0
            onSwipeDismiss?()
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        let ext = item.fileURL.pathExtension.isEmpty ? "png" : item.fileURL.pathExtension
        let safe = item.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        return "\(safe).\(ext)"
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.copyItem(at: item.fileURL, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

private struct DraggableThumbnailRepresentable: NSViewRepresentable {
    let item: CaptureItem
    let swipeEnabled: Bool
    let onSwipeDismiss: () -> Void
    let onDoubleClick: () -> Void

    func makeNSView(context: Context) -> DraggableCaptureThumbnailNSView {
        let view = DraggableCaptureThumbnailNSView(item: item, swipeEnabled: swipeEnabled)
        view.onSwipeDismiss = onSwipeDismiss
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DraggableCaptureThumbnailNSView, context: Context) {
        nsView.item = item
        nsView.swipeEnabled = swipeEnabled
        nsView.onSwipeDismiss = onSwipeDismiss
        nsView.onDoubleClick = onDoubleClick
    }
}

private final class QuickAccessCardLocalState: ObservableObject {
    @Published var isHovered = false
    @Published var copiedBadge = false
}

private struct QuickAccessCardView: View {
    let item: CaptureItem
    let showFileInfo: Bool
    let swipeEnabled: Bool
    let onCopy: () -> Void
    let onSave: () -> Void
    let onAnnotate: () -> Void
    let onPin: () -> Void
    let onOCR: () -> Void
    let onCloud: () -> Void
    let onClose: () -> Void
    let onHoverChanged: (Bool) -> Void

    @StateObject private var local = QuickAccessCardLocalState()

    var body: some View {
        VStack(spacing: 8) {
            // Live draggable preview area
            ZStack(alignment: .topLeading) {
                DraggableThumbnailRepresentable(
                    item: item,
                    swipeEnabled: swipeEnabled,
                    onSwipeDismiss: onClose,
                    onDoubleClick: onAnnotate
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .concentricClip(fallbackRadius: 12)

                // Top corner controls (Close left, Pin + Annotate right)
                LiquidGlassContainer(spacing: 6) {
                    HStack {
                        circleButton(symbol: "xmark", help: "关闭（双指轻扫可隐藏）") { onClose() }
                        Spacer()
                        if item.kind == .screenshot {
                            circleButton(symbol: "pin.fill", help: "置顶贴图") { onPin() }
                        }
                        circleButton(symbol: item.kind == .video ? "film" : "pencil", help: item.kind == .video ? "在演播室中编辑" : "标注编辑") {
                            onAnnotate()
                        }
                    }
                }
                .padding(8)
                .opacity(local.isHovered ? 1.0 : 0.82)

                // Bottom-left media / file info pill
                if showFileInfo {
                    VStack {
                        Spacer()
                        HStack {
                            HStack(spacing: 5) {
                                if item.kind != .screenshot {
                                    Image(systemName: item.kind == .video ? "video.fill" : "sparkles")
                                        .font(.system(size: 9))
                                }
                                Text(item.formattedDuration ?? item.dimensionsLabel)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                Text("·")
                                Text(item.formattedFileSize)
                                    .font(.system(size: 10))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .liquidGlassSurface(in: Capsule(), clear: true)
                            Spacer()
                        }
                        .padding(8)
                    }
                }

                // Copied feedback badge
                if local.copiedBadge {
                    VStack {
                        Spacer()
                        Text("已复制!")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .liquidGlassSurface(in: Capsule(), tint: Color(hex: "#2563EB"))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            // Signature ChengYing Liquid Glass bottom action pills: Copy, Save, OCR, Cloud
            LiquidGlassContainer(spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        onCopy()
                        local.copiedBadge = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { local.copiedBadge = false }
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))

                    Button {
                        onSave()
                    } label: {
                        Label("保存", systemImage: "square.and.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .liquidGlassButton()

                    if item.kind == .screenshot {
                        iconActionButton(symbol: "text.viewfinder", help: "识别文字 (OCR)") { onOCR() }
                    }
                    iconActionButton(symbol: "icloud.and.arrow.up", help: "上传云端并复制链接") { onCloud() }
                }
            }
        }
        .padding(10)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) { local.isHovered = hovering }
            onHoverChanged(hovering)
        }
    }

    private func circleButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .liquidGlassSurface(in: Circle(), clear: true, interactive: true)
        .help(help)
    }

    private func iconActionButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
        }
        .controlSize(.small)
        .liquidGlassButton()
        .help(help)
    }
}

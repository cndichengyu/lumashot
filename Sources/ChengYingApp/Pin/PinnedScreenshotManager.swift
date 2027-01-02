import AppKit
import ChengYingCore
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class PinnedWindowState: ObservableObject {
    @Published var opacity: Double = 1.0
    @Published var isLocked: Bool = false
    @Published var isHovered: Bool = false
    let image: CGImage
    let title: String

    init(image: CGImage, title: String) {
        self.image = image
        self.title = title
    }
}

/// Manages borderless always-on-top Pinned Screenshots with aspect-locked resizing,
/// opacity control, arrow-key precision nudging (1pt / Shift 10pt), and Lock Mode (click-through
/// with a tiny clickable floating unlock pill so the user can always unlock cleanly!).
@MainActor
public final class PinnedScreenshotManager {
    private struct PinnedEntry {
        let id: UUID
        let state: PinnedWindowState
        let panel: NonActivatingPanel
        var unlockPill: NonActivatingPanel?
    }

    private var entries: [UUID: PinnedEntry] = [:]
    private var keyMonitor: Any?
    public var onAnnotatePinned: ((CGImage, String) -> Void)?
    public var onStateChanged: (() -> Void)?

    public var hasLockedWindows: Bool {
        entries.values.contains(where: { $0.state.isLocked })
    }

    public init() {
        installArrowKeyMonitor()
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    public func pin(image: CGImage, title: String) {
        let id = UUID()
        let state = PinnedWindowState(image: image, title: title)

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let maxW = screen.visibleFrame.width * 0.55
        let maxH = screen.visibleFrame.height * 0.55
        let scale = min(1.0, min(maxW / max(CGFloat(image.width), 1), maxH / max(CGFloat(image.height), 1)))
        let initialSize = NSSize(
            width: max(140, CGFloat(image.width) * scale),
            height: max(100, CGFloat(image.height) * scale)
        )

        let panel = NonActivatingPanel(
            contentRect: NSRect(
                x: screen.visibleFrame.midX - initialSize.width * 0.5,
                y: screen.visibleFrame.midY - initialSize.height * 0.5,
                width: initialSize.width,
                height: initialSize.height
            ),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.allowKeyFocus = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.aspectRatio = initialSize
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let rootView = PinnedScreenshotView(
            state: state,
            onClose: { [weak self] in self?.close(id: id) },
            onToggleLock: { [weak self] in self?.toggleLock(id: id) },
            onCopy: { ImageExporter.copyToPasteboard(image: image) },
            onAnnotate: { [weak self] in self?.onAnnotatePinned?(image, title) },
            onResetSize: { [weak self] in self?.resetToActualSize(id: id) },
            onOpacityChanged: { [weak self] value in
                self?.entries[id]?.panel.alphaValue = CGFloat(value)
            }
        )
        panel.contentView = NSHostingView(rootView: rootView)
        panel.orderFrontRegardless()

        entries[id] = PinnedEntry(id: id, state: state, panel: panel, unlockPill: nil)
        onStateChanged?()
    }

    public func toggleLock(id: UUID) {
        guard var entry = entries[id] else { return }
        entry.state.isLocked.toggle()
        entry.panel.ignoresMouseEvents = entry.state.isLocked
        entry.panel.isMovableByWindowBackground = !entry.state.isLocked

        if entry.state.isLocked {
            // Spawn a tiny floating clickable Unlock pill pinned at top-right corner so user can always unlock!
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
                .liquidGlassSurface(in: Circle(), interactive: true, tint: Color(hex: "#2563EB"))
                .help("点击解锁置顶贴图")
            )
            pill.orderFrontRegardless()
            entry.unlockPill = pill
        } else {
            entry.unlockPill?.orderOut(nil)
            entry.unlockPill = nil
        }

        entries[id] = entry
        onStateChanged?()
    }

    public func unlockAll() {
        for id in Array(entries.keys) {
            if entries[id]?.state.isLocked == true {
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

    private func resetToActualSize(id: UUID) {
        guard let entry = entries[id] else { return }
        let scale = entry.panel.screen?.backingScaleFactor ?? 2.0
        let w = max(120, CGFloat(entry.state.image.width) / scale)
        let h = max(80, CGFloat(entry.state.image.height) / scale)
        let origin = entry.panel.frame.origin
        entry.panel.setFrame(NSRect(x: origin.x, y: origin.y, width: w, height: h), display: true, animate: true)
    }

    private func installArrowKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let keyWin = NSApp.keyWindow,
                  let entry = self.entries.values.first(where: { $0.panel === keyWin && !$0.state.isLocked }) else {
                return event
            }
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            var origin = entry.panel.frame.origin
            switch event.keyCode {
            case 123: origin.x -= step; entry.panel.setFrameOrigin(origin); return nil
            case 124: origin.x += step; entry.panel.setFrameOrigin(origin); return nil
            case 125: origin.y -= step; entry.panel.setFrameOrigin(origin); return nil
            case 126: origin.y += step; entry.panel.setFrameOrigin(origin); return nil
            case 53: self.close(id: entry.id); return nil // Esc closes focused pinned screenshot
            default: return event
            }
        }
    }
}

private struct PinnedScreenshotView: View {
    @ObservedObject var state: PinnedWindowState
    let onClose: () -> Void
    let onToggleLock: () -> Void
    let onCopy: () -> Void
    let onAnnotate: () -> Void
    let onResetSize: () -> Void
    let onOpacityChanged: (Double) -> Void

    var body: some View {
        ZStack {
            Image(decorative: state.image, scale: 1.0)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(state.isLocked ? Color(hex: "#2563EB").opacity(0.6) : Color.white.opacity(0.22), lineWidth: state.isLocked ? 2 : 1)
                )

            if state.isHovered && !state.isLocked {
                VStack {
                    // Top-left circular X close & top-right circular Lock Mode padlock
                    LiquidGlassContainer(spacing: 8) {
                        HStack {
                            Button(action: onClose) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 26, height: 26)
                            }
                            .buttonStyle(.plain)
                            .liquidGlassSurface(in: Circle(), clear: true, interactive: true)
                            .help("关闭置顶贴图")

                            Spacer()

                            Button(action: onToggleLock) {
                                Image(systemName: "lock.open.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 26, height: 26)
                            }
                            .buttonStyle(.plain)
                            .liquidGlassSurface(in: Circle(), clear: true, interactive: true)
                            .help("开启鼠标穿透锁定模式")
                        }
                    }
                    .padding(8)

                    Spacer()

                    // Bottom hover Liquid Glass toolbar: Opacity slider + Copy / Annotate / 1:1
                    HStack(spacing: 8) {
                        Image(systemName: "circle.lefthalf.filled")
                            .font(.system(size: 10))
                        Slider(value: $state.opacity, in: 0.2...1.0)
                            .controlSize(.mini)
                            .frame(width: 72)
                            .onChange(of: state.opacity) { _, newVal in
                                onOpacityChanged(newVal)
                            }
                        Button(action: onCopy) {
                            Image(systemName: "doc.on.doc").font(.system(size: 11))
                        }.buttonStyle(.plain).help("复制")

                        Button(action: onAnnotate) {
                            Image(systemName: "pencil").font(.system(size: 11))
                        }.buttonStyle(.plain).help("标注")

                        Button("1:1", action: onResetSize)
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .bold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassSurface(in: Capsule(), interactive: true)
                    .padding(.bottom, 8)
                }
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                state.isHovered = hovering
            }
        }
    }
}

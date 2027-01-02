import AppKit
import ChengYingCore
import Combine
import SwiftUI

@MainActor
final class KeystrokeHUDState: ObservableObject {
    @Published var currentText: String = ""
    @Published var style: KeystrokeStyle = .dark
    @Published var scale: Double = 1.0
}

/// Floating live keystroke indicator pill (e.g. `⇧⌘F`) during screen recordings,
/// supporting Dark/Light style, configurable position & scale, and All Keys vs Command Shortcuts filter.
@MainActor
public final class KeystrokeHUDController {
    private var panel: NonActivatingPanel?
    private let state = KeystrokeHUDState()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var fadeTimer: Timer?
    private var onlyCommandKeys = false
    private var showVisual = false

    public var onKeystrokeCaptured: ((String, Bool) -> Void)?

    public init() {}

    deinit {
        if let g = globalMonitor { NSEvent.removeMonitor(g) }
        if let l = localMonitor { NSEvent.removeMonitor(l) }
    }

    public func start(
        showVisualHUD: Bool,
        position: KeystrokePosition,
        style: KeystrokeStyle,
        scale: Double,
        onlyCommandKeys: Bool
    ) {
        stop()
        self.showVisual = showVisualHUD
        self.onlyCommandKeys = onlyCommandKeys
        state.style = style
        state.scale = scale
        state.currentText = ""

        if showVisualHUD {
            let width: CGFloat = 280
            let height: CGFloat = 64
            let screen = NSScreen.main ?? NSScreen.screens[0]
            let vis = screen.visibleFrame
            let origin: NSPoint
            switch position {
            case .bottomCenter:
                origin = NSPoint(x: vis.midX - width * 0.5, y: vis.minY + 90)
            case .bottomLeft:
                origin = NSPoint(x: vis.minX + 36, y: vis.minY + 90)
            case .bottomRight:
                origin = NSPoint(x: vis.maxX - width - 36, y: vis.minY + 90)
            case .topCenter:
                origin = NSPoint(x: vis.midX - width * 0.5, y: vis.maxY - height - 48)
            }

            let panel = NonActivatingPanel(
                contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .statusBar
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: KeystrokePillView(state: state))
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            self.panel = panel
        }

        let handler: (NSEvent) -> Void = { [weak self] event in
            self?.handleKeyEvent(event)
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            Task { @MainActor in handler(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handler(event)
            return event
        }
    }

    public func stop() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        if let g = globalMonitor { NSEvent.removeMonitor(g); globalMonitor = nil }
        if let l = localMonitor { NSEvent.removeMonitor(l); localMonitor = nil }
        if let panel {
            LiquidGlassHosting.teardownContentView(of: panel)
            panel.orderOut(nil)
        }
        panel = nil
    }

    private func handleKeyEvent(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let isCommand = mods.contains(.command) || mods.contains(.control) || mods.contains(.option)
        if onlyCommandKeys && !isCommand {
            return
        }

        let formatted = formatKeystroke(event: event, mods: mods)
        guard !formatted.isEmpty else { return }

        onKeystrokeCaptured?(formatted, isCommand)

        guard showVisual, let panel else { return }
        state.currentText = formatted
        panel.alphaValue = 1
        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 1.35, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let panel = self?.panel else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    panel.animator().alphaValue = 0
                }
            }
        }
    }

    private func formatKeystroke(event: NSEvent, mods: NSEvent.ModifierFlags) -> String {
        var prefix = ""
        if mods.contains(.control) { prefix += "⌃" }
        if mods.contains(.option) { prefix += "⌥" }
        if mods.contains(.shift) { prefix += "⇧" }
        if mods.contains(.command) { prefix += "⌘" }

        let keyLabel: String
        switch event.keyCode {
        case 36, 76: keyLabel = "↩"
        case 48: keyLabel = "⇥"
        case 49: keyLabel = "␣"
        case 51: keyLabel = "⌫"
        case 53: keyLabel = "⎋"
        case 123: keyLabel = "←"
        case 124: keyLabel = "→"
        case 125: keyLabel = "↓"
        case 126: keyLabel = "↑"
        default:
            let chars = event.charactersIgnoringModifiers?.uppercased() ?? ""
            keyLabel = chars.trimmingCharacters(in: .controlCharacters)
        }
        return prefix + keyLabel
    }
}

private struct KeystrokePillView: View {
    @ObservedObject var state: KeystrokeHUDState

    var body: some View {
        HStack {
            Spacer()
            if !state.currentText.isEmpty {
                Text(state.currentText)
                    .font(.system(size: CGFloat(22 * state.scale), weight: .semibold, design: .rounded))
                    .foregroundColor(state.style == .dark ? .white : .black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .liquidGlassSurface(
                        in: Capsule(),
                        clear: false,
                        interactive: false,
                        tint: state.style == .dark ? Color.black.opacity(0.45) : Color.white.opacity(0.65)
                    )
            }
            Spacer()
        }
    }
}

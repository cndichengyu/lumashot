import AppKit
import ChengYingCore
import Combine
import SwiftUI

@MainActor
final class RecordingHUDState: ObservableObject {
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isPaused: Bool = false
}

/// Compact translucent segmented recording control HUD:
/// [ ● 1:24 (Stop) | || (Pause/Resume) | ↺ (Restart) | 🗑 (Discard) ]
/// Automatically registered in OverlayWindowRegistry so it never appears inside the captured video.
@MainActor
public final class RecordingHUDController {
    private var panel: NonActivatingPanel?
    private let state = RecordingHUDState()

    public init() {}

    public func show(
        onStop: @escaping () -> Void,
        onTogglePause: @escaping () -> Void,
        onRestart: @escaping () -> Void,
        onDiscard: @escaping () -> Void
    ) {
        hide()
        state.elapsedSeconds = 0
        state.isPaused = false

        let width: CGFloat = 232
        let height: CGFloat = 46
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let origin = NSPoint(
            x: screen.visibleFrame.midX - width * 0.5,
            y: screen.visibleFrame.minY + 26
        )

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
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = RecordingHUDView(
            state: state,
            onStop: onStop,
            onTogglePause: onTogglePause,
            onRestart: onRestart,
            onDiscard: onDiscard
        )
        panel.contentView = LiquidGlassHosting.makePanelContent(
            rootView: view,
            cornerRadius: 23,
            interactive: true
        )
        OverlayWindowRegistry.shared.register(panel)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    public func update(elapsed: TimeInterval, isPaused: Bool) {
        state.elapsedSeconds = elapsed
        state.isPaused = isPaused
    }

    public func hide() {
        if let panel {
            OverlayWindowRegistry.shared.unregister(panel)
            LiquidGlassHosting.teardownContentView(of: panel)
            panel.orderOut(nil)
        }
        panel = nil
    }
}

private struct RecordingHUDView: View {
    @ObservedObject var state: RecordingHUDState
    let onStop: () -> Void
    let onTogglePause: () -> Void
    let onRestart: () -> Void
    let onDiscard: () -> Void

    private var formattedTime: String {
        let total = max(0, Int(state.elapsedSeconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var body: some View {
        HStack(spacing: 0) {
            // Stop button + live red duration indicator
            Button(action: onStop) {
                HStack(spacing: 7) {
                    ZStack {
                        Circle()
                            .stroke(Color.red.opacity(0.95), lineWidth: 1.8)
                            .frame(width: 18, height: 18)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.red)
                            .frame(width: 7, height: 7)
                    }
                    Text(formattedTime)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(state.isPaused ? .orange : Color(hex: "#F87171"))
                }
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            .help("停止录制")

            hairline

            hudButton(symbol: state.isPaused ? "play.fill" : "pause.fill", help: state.isPaused ? "继续录制" : "暂停录制", action: onTogglePause)
            hairline
            hudButton(symbol: "arrow.counterclockwise", help: "重新录制", action: onRestart)
            hairline
            hudButton(symbol: "trash", help: "丢弃录制", action: onDiscard)
        }
        .frame(height: 44)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.15))
            .frame(width: 1, height: 20)
    }

    private func hudButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.primary)
                .frame(width: 38, height: 44)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

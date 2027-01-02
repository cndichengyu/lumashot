import AppKit
import ChengYingCore
import SwiftUI

@MainActor
public final class SelfTimerHUDController {
    private var panel: NonActivatingPanel?
    private var timer: Timer?
    private var remaining: Int = 5
    private var totalSeconds: Int = 5

    public init() {}

    public func start(
        seconds: Int,
        playSound: Bool,
        onComplete: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        cancel()
        totalSeconds = max(1, seconds)
        remaining = totalSeconds

        let panel = NonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        if let screen = NSScreen.main {
            let x = screen.frame.midX - 110
            let y = screen.frame.midY - 110
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        self.panel = panel
        OverlayWindowRegistry.shared.register(panel)
        updateHUD(onNow: { [weak self] in
            self?.cancel()
            onComplete()
        }, onCancel: { [weak self] in
            self?.cancel()
            onCancel()
        })

        panel.orderFrontRegardless()
        SoundEffectPlayer.playTick(enabled: playSound)

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.remaining -= 1
                if self.remaining <= 0 {
                    self.cancel()
                    onComplete()
                } else {
                    SoundEffectPlayer.playTick(enabled: playSound)
                    self.updateHUD(onNow: { [weak self] in
                        self?.cancel()
                        onComplete()
                    }, onCancel: { [weak self] in
                        self?.cancel()
                        onCancel()
                    })
                }
            }
        }
    }

    public func cancel() {
        timer?.invalidate()
        timer = nil
        if let panel {
            OverlayWindowRegistry.shared.unregister(panel)
            LiquidGlassHosting.teardownContentView(of: panel)
            panel.orderOut(nil)
        }
        panel = nil
    }

    private func updateHUD(onNow: @escaping () -> Void, onCancel: @escaping () -> Void) {
        let progress = Double(remaining) / Double(max(1, totalSeconds))
        let view = SelfTimerHUDView(remaining: remaining, progress: progress, onNow: onNow, onCancel: onCancel)
        panel?.contentView = LiquidGlassHosting.makePanelContent(rootView: view, cornerRadius: 28, interactive: true)
    }
}

private struct SelfTimerHUDView: View {
    let remaining: Int
    let progress: Double
    let onNow: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.14), lineWidth: 8)
                    .frame(width: 112, height: 112)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color(hex: "#2563EB"), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 112, height: 112)
                    .animation(.easeInOut(duration: 0.25), value: progress)

                Text("\(remaining)")
                    .font(.system(size: 48, weight: .bold, design: .rounded))
            }

            LiquidGlassContainer(spacing: 8) {
                HStack(spacing: 10) {
                    Button("取消") { onCancel() }
                        .controlSize(.small)
                        .liquidGlassButton()

                    Button("立即捕获") { onNow() }
                        .controlSize(.small)
                        .liquidGlassButton(prominent: true, tint: Color(hex: "#2563EB"))
                }
            }
        }
        .padding(22)
    }
}

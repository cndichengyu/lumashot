import AppKit
import ChengYingCore
import SwiftUI

/// Authentic macOS 27 System Settings style Permissions Assistant built with
/// `AppleSettingsPalette`, `AppleSettingsHeroCard`, `AppleSettingsCard`, and Liquid Glass actions.
@MainActor
public final class PermissionsWindowController {
    private var window: NSWindow?
    private var closeObserver: WindowCloseObserver?

    public init() {}

    public func show() {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = PermissionsView(onClose: { [weak self] in
            self?.window?.close()
        })

        let win = LiquidGlassHosting.makeNativeWindow(
            rootView: view,
            title: "澄影权限管理",
            size: NSSize(width: 520, height: 530),
            minSize: NSSize(width: 480, height: 480),
            styleMask: [.titled, .closable, .fullSizeContentView],
            hideTitlebarChrome: true
        )

        let observer = WindowCloseObserver { [weak self] in
            self?.window = nil
            self?.closeObserver = nil
        }
        win.delegate = observer
        self.closeObserver = observer
        self.window = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

final class PermissionsViewState: ObservableObject {
    @Published var status = ScreenCaptureService.checkPermissions()
}

struct PermissionsView: View {
    @StateObject private var viewState = PermissionsViewState()
    let onClose: () -> Void

    private var status: PermissionStatus { viewState.status }

    var body: some View {
        ZStack(alignment: .top) {
            AppleSettingsPalette.detailCanvas
                .ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 14) {
                        AppleSettingsHeroCard(
                            symbol: "hand.raised.fill",
                            color: Color(hex: "#007AFF"),
                            title: "系统权限配置",
                            subtitle: "授予以下系统权限后，澄影即可完整启用截图、滚动长截图、录屏与点击高亮。"
                        )

                        AppleSettingsCard {
                            permissionRow(
                                title: "录屏与系统录音",
                                subtitle: "截图、长截图、文字识别与录屏所必需",
                                symbol: "rectangle.dashed.badge.record",
                                color: Color(hex: "#007AFF"),
                                granted: status.screenRecording,
                                requiredBadge: true,
                                action: {
                                    ScreenCaptureService.requestScreenRecordingPermission()
                                    openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                                }
                            )
                            AppleSettingsRowDivider(insetIcon: true)
                            permissionRow(
                                title: "辅助功能",
                                subtitle: "用于长截图自动滚动、点击波纹与按键显示",
                                symbol: "cursorarrow.click.2",
                                color: Color(hex: "#AF52DE"),
                                granted: status.accessibility,
                                requiredBadge: false,
                                action: {
                                    openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                                }
                            )
                            AppleSettingsRowDivider(insetIcon: true)
                            permissionRow(
                                title: "摄像头",
                                subtitle: "可选 — 录屏时叠加悬浮摄像头圆窗",
                                symbol: "video.fill",
                                color: Color(hex: "#34C759"),
                                granted: status.camera,
                                requiredBadge: false,
                                action: {
                                    Task {
                                        _ = await ScreenCaptureService.requestCameraPermission()
                                        refresh()
                                    }
                                }
                            )
                            AppleSettingsRowDivider(insetIcon: true)
                            permissionRow(
                                title: "麦克风",
                                subtitle: "可选 — 录屏时同步录制人声解说",
                                symbol: "mic.fill",
                                color: Color(hex: "#FF9500"),
                                granted: status.microphone,
                                requiredBadge: false,
                                action: {
                                    Task {
                                        _ = await ScreenCaptureService.requestMicrophonePermission()
                                        refresh()
                                    }
                                }
                            )
                        }
                    }
                    .padding(.top, 44)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                }
                .liquidScrollEdgeSoft()

                Divider().opacity(0.45)

                // Bottom Liquid Glass Action Bar
                LiquidGlassContainer(spacing: 10) {
                    HStack {
                        Button("刷新状态") { refresh() }
                            .liquidGlassButton()
                        Spacer()
                        Button("完成") { onClose() }
                            .keyboardShortcut(.defaultAction)
                            .liquidGlassButton(prominent: true, tint: Color(hex: "#007AFF"))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }

            TitlebarDragView()
                .frame(height: 38)
        }
        .ignoresSafeArea(.all, edges: .top)
        .onAppear { refresh() }
    }

    private func refresh() {
        viewState.status = ScreenCaptureService.checkPermissions()
    }

    private func openSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private func permissionRow(
        title: String,
        subtitle: String,
        symbol: String,
        color: Color,
        granted: Bool,
        requiredBadge: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            AppleSettingsIconBadge(symbol: symbol, color: granted ? Color(hex: "#34C759") : color, size: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(.primary)
                    if requiredBadge {
                        Text("必需")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundColor(.orange)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 8)

            if granted {
                Label("已授权", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(hex: "#34C759"))
            } else {
                Button("前往授权") { action() }
                    .controlSize(.small)
                    .liquidGlassButton()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 54)
    }
}

extension Color {
    init(hex: String) {
        self = CodableColor(hex: hex).swiftUIColor
    }
}

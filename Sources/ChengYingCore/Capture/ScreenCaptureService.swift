import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ScreenCaptureKit

public struct CapturableWindowInfo: Identifiable, Hashable, Sendable {
    public let windowID: CGWindowID
    public let title: String
    public let appName: String
    public let bundleIdentifier: String?
    /// CoreGraphics global top-left frame.
    public let cgFrame: CGRect
    /// AppKit global bottom-left frame.
    public let appKitFrame: CGRect

    public var id: CGWindowID { windowID }
}

public struct PermissionStatus: Equatable, Sendable {
    public let screenRecording: Bool
    public let accessibility: Bool
    public let camera: Bool
    public let microphone: Bool

    public init(screenRecording: Bool, accessibility: Bool, camera: Bool, microphone: Bool) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.camera = camera
        self.microphone = microphone
    }
}

public enum ScreenCaptureError: Error, LocalizedError {
    case permissionDenied
    case displayNotFound
    case windowNotFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "需要“屏幕录制”权限。请在 系统设置 → 隐私与安全性 → 录屏与系统录音 中勾选「澄影」。"
        case .displayNotFound:
            return "未找到目标显示器。"
        case .windowNotFound:
            return "未找到目标窗口。"
        case .captureFailed(let message):
            return "屏幕捕获失败：\(message)"
        }
    }
}

public final class ScreenCaptureService: @unchecked Sendable {
    public init() {}

    // MARK: - Permissions

    public static func checkPermissions() -> PermissionStatus {
        let screen = CGPreflightScreenCaptureAccess()
        let accessibility = AXIsProcessTrusted()
        let camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        return PermissionStatus(screenRecording: screen, accessibility: accessibility, camera: camera, microphone: mic)
    }

    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func requestCameraPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    public static func requestMicrophonePermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    // MARK: - Display & Window Discovery

    @MainActor
    public static func currentDisplays() -> [DisplayGeometry] {
        let primaryID = CGMainDisplayID()
        return NSScreen.screens.compactMap { screen in
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let displayID = CGDirectDisplayID(num.uint32Value)
            return DisplayGeometry(
                displayID: displayID,
                appKitFrame: screen.frame,
                scaleFactor: screen.backingScaleFactor,
                isPrimary: displayID == primaryID
            )
        }
    }

    @MainActor
    public static func primaryDisplayHeight() -> CGFloat {
        let primaryID = CGMainDisplayID()
        if let primary = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == primaryID
        }) {
            return primary.frame.height
        }
        return NSScreen.main?.frame.height ?? 900
    }

    public func listCapturableWindows(excludingWindowIDs: Set<CGWindowID> = []) async throws -> [CapturableWindowInfo] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let primaryHeight = await Self.primaryDisplayHeight()
        let currentPID = ProcessInfo.processInfo.processIdentifier

        return content.windows.compactMap { window in
            guard window.isOnScreen,
                  window.frame.width >= 20,
                  window.frame.height >= 20,
                  window.windowLayer == 0,
                  !excludingWindowIDs.contains(window.windowID),
                  window.owningApplication?.processID != currentPID else {
                return nil
            }
            let appName = window.owningApplication?.applicationName ?? "Window"
            let title = window.title ?? ""
            let appKitFrame = CoordinateConverter.cgToAppKit(rect: window.frame, primaryDisplayHeight: primaryHeight)
            return CapturableWindowInfo(
                windowID: window.windowID,
                title: title,
                appName: appName,
                bundleIdentifier: window.owningApplication?.bundleIdentifier,
                cgFrame: window.frame,
                appKitFrame: appKitFrame
            )
        }
    }

    // MARK: - Captures via ScreenCaptureKit (macOS 14+ SCScreenshotManager)

    public func captureFullscreen(
        displayID: CGDirectDisplayID? = nil,
        excludingWindowIDs: Set<CGWindowID> = [],
        showsCursor: Bool = false,
        retina2x: Bool = true
    ) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let displays = await Self.currentDisplays()
        let targetID = displayID ?? displays.first(where: \.isPrimary)?.displayID ?? CGMainDisplayID()

        guard let scDisplay = content.displays.first(where: { $0.displayID == targetID }) ?? content.displays.first else {
            throw ScreenCaptureError.displayNotFound
        }

        let geometry = displays.first(where: { $0.displayID == scDisplay.displayID })
        let scale: CGFloat = retina2x ? (geometry?.scaleFactor ?? 2.0) : 1.0

        let excluded = content.windows.filter { excludingWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)

        let config = SCStreamConfiguration()
        config.showsCursor = showsCursor
        config.width = max(1, Int(round(CGFloat(scDisplay.width) * scale)))
        config.height = max(1, Int(round(CGFloat(scDisplay.height) * scale)))
        config.scalesToFit = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    public func captureArea(
        appKitRect: CGRect,
        excludingWindowIDs: Set<CGWindowID> = [],
        showsCursor: Bool = false,
        retina2x: Bool = true
    ) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let displays = await Self.currentDisplays()
        let primaryHeight = await Self.primaryDisplayHeight()

        guard let geometry = CoordinateConverter.bestDisplay(forAppKitRect: appKitRect, displays: displays),
              let scDisplay = content.displays.first(where: { $0.displayID == geometry.displayID }) ?? content.displays.first else {
            throw ScreenCaptureError.displayNotFound
        }

        let clampedAppKit = CoordinateConverter.clamp(rect: appKitRect.standardized, inside: geometry.appKitFrame)
        let localSourceRect = CoordinateConverter.appKitToDisplayLocalCG(
            rect: clampedAppKit,
            display: geometry,
            primaryDisplayHeight: primaryHeight
        )
        let scale: CGFloat = retina2x ? geometry.scaleFactor : 1.0
        let pixels = CoordinateConverter.pixelSize(for: localSourceRect, scaleFactor: scale)

        let excluded = content.windows.filter { excludingWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)

        let config = SCStreamConfiguration()
        config.sourceRect = localSourceRect
        config.width = pixels.width
        config.height = pixels.height
        config.showsCursor = showsCursor
        config.scalesToFit = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    public func captureWindow(
        windowID: CGWindowID,
        style: WindowCaptureStyle = .transparent,
        includeShadow: Bool = true,
        backgroundConfig: BackgroundConfiguration? = nil,
        showsCursor: Bool = false,
        retina2x: Bool = true
    ) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
            throw ScreenCaptureError.windowNotFound
        }

        let displays = await Self.currentDisplays()
        let primaryHeight = await Self.primaryDisplayHeight()
        let appKitRect = CoordinateConverter.cgToAppKit(rect: scWindow.frame, primaryDisplayHeight: primaryHeight)
        let scale: CGFloat = retina2x ? (CoordinateConverter.bestDisplay(forAppKitRect: appKitRect, displays: displays)?.scaleFactor ?? 2.0) : 1.0

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.showsCursor = showsCursor
        config.ignoreShadowsSingleWindow = !includeShadow
        config.width = max(1, Int(round(scWindow.frame.width * scale)))
        config.height = max(1, Int(round(scWindow.frame.height * scale)))

        let raw = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

        if style == .withBackground {
            var bg = backgroundConfig ?? BackgroundConfiguration(
                enabled: true,
                kind: .gradient,
                gradientID: "g01",
                padding: 56,
                inset: 0,
                autoBalance: false,
                shadowIntensity: 0.45,
                cornerRadius: 12
            )
            bg.enabled = true
            if bg.kind == .none { bg.kind = .gradient }
            return BackgroundRenderer.composite(foreground: raw, configuration: bg) ?? raw
        }

        return raw
    }
}

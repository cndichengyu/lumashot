import AppKit
import CoreGraphics
import Foundation

/// Tracks all ChengYing HUD and overlay window IDs so ScreenCaptureKit excludes them from captures.
@MainActor
public final class OverlayWindowRegistry {
    public static let shared = OverlayWindowRegistry()
    private var windows = NSHashTable<NSWindow>.weakObjects()

    private init() {}

    public func register(_ window: NSWindow) {
        windows.add(window)
    }

    public func unregister(_ window: NSWindow) {
        windows.remove(window)
    }

    public var excludedWindowIDs: Set<CGWindowID> {
        var ids = Set<CGWindowID>()
        for window in windows.allObjects {
            if window.windowNumber > 0 {
                ids.insert(CGWindowID(window.windowNumber))
            }
        }
        return ids
    }
}

/// Custom non-activating floating panel that never steals keyboard focus from the active user application.
public final class NonActivatingPanel: NSPanel {
    public var allowKeyFocus: Bool = false

    public override var canBecomeKey: Bool { allowKeyFocus }
    public override var canBecomeMain: Bool { false }
}

/// Key-capable borderless window for fullscreen interactive capture overlays.
public final class KeyableOverlayWindow: NSWindow {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }
}

/// Reusable NSWindowDelegate that guarantees complete SwiftUI/bitmap teardown whenever a user
/// closes a window via the red traffic light (`×`), `⌘W`, or programmatic close.
@MainActor
public final class WindowCloseObserver: NSObject, NSWindowDelegate {
    private let onClose: () -> Void
    private var didFire = false

    public init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init()
    }

    public func windowWillClose(_ notification: Notification) {
        guard !didFire else { return }
        didFire = true
        if let win = notification.object as? NSWindow {
            LiquidGlassHosting.teardownContentView(of: win)
        }
        onClose()
    }
}

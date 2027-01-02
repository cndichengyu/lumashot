import AppKit
import ChengYingCore
import Foundation

/// Displays clean click-through wallpaper windows right above macOS desktop icons (`kCGDesktopIconWindowLevel + 1`)
/// for instant zero-flicker "Hide Desktop Icons" mode without restarting Finder.
@MainActor
public final class DesktopCoverOverlayManager {
    private var windows: [NSWindow] = []

    public init() {}

    public func setVisible(_ visible: Bool) {
        if visible {
            show()
        } else {
            hide()
        }
    }

    private func show() {
        hide()
        for screen in NSScreen.screens {
            let win = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            win.isOpaque = true
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.backgroundColor = .clear

            let imageView = NSImageView(frame: NSRect(origin: .zero, size: screen.frame.size))
            imageView.imageScaling = .scaleAxesIndependently

            if let wallpaperURL = NSWorkspace.shared.desktopImageURL(for: screen),
               let wallpaperImage = NSImage(contentsOf: wallpaperURL) {
                imageView.image = wallpaperImage
            } else if let fallbackCG = BackgroundRenderer.renderBackgroundOnly(
                configuration: BackgroundConfiguration(enabled: true, kind: .wallpaper, wallpaperID: "w_sonoma"),
                size: screen.frame.size
            ) {
                imageView.image = NSImage(cgImage: fallbackCG, size: screen.frame.size)
            }

            win.contentView = imageView
            win.orderFront(nil)
            windows.append(win)
        }
    }

    private func hide() {
        for win in windows {
            win.orderOut(nil)
        }
        windows.removeAll()
    }
}

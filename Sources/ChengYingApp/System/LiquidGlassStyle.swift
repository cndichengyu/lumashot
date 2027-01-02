import AppKit
import SwiftUI

/// Unified Apple macOS 26 / 27 Liquid Glass design system wrapping:
/// - AppKit `NSGlassEffectView` (+ macOS 27 `effectIsInteractive`)
/// - AppKit `NSHostingController` + `.unified` toolbar bridging SwiftUI `.toolbar`, `.searchable`,
///   `.navigationTitle`, `.inspector`, and `NavigationSplitView` directly into macOS 26/27 Liquid Glass chrome
/// - SwiftUI `GlassEffectContainer`, `.glassEffect(_:in:)`, `.buttonStyle(.glass / .glassProminent)`,
///   `ConcentricRectangle`, `.scrollEdgeEffectStyle(.soft, for: .all)`, and `.backgroundExtensionEffect()`
/// - Authentic macOS 27 System Settings visual primitives (`AppleSettingsPalette`, `AppleSettingsHeroCard`,
///   `AppleSettingsCard`, `AppleSettingsRow`, `VisualEffectBackground`, `TitlebarDragView`).
@MainActor
public enum LiquidGlassHosting {
    /// Creates a modern first-party macOS 26/27 `NSWindow` hosted via `NSHostingController`.
    /// Set `hideTitlebarChrome: true` for System Settings–style full-bleed sidebar windows where
    /// traffic lights sit cleanly inside the top-left of the sidebar with no empty toolbar strip.
    public static func makeNativeWindow<Content: View>(
        rootView: Content,
        title: String,
        size: NSSize,
        minSize: NSSize? = nil,
        styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        toolbarStyle: NSWindow.ToolbarStyle = .unified,
        darkAppearance: Bool = false,
        hideTitlebarChrome: Bool = false
    ) -> NSWindow {
        let controller = NSHostingController(rootView: rootView)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.titlebarAppearsTransparent = true
        win.titlebarSeparatorStyle = .none
        if hideTitlebarChrome {
            win.titleVisibility = .hidden
        } else {
            win.toolbarStyle = toolbarStyle
        }
        if darkAppearance {
            win.appearance = NSAppearance(named: .darkAqua)
        }
        if let minSize {
            win.minSize = minSize
        }
        win.contentViewController = controller
        win.setContentSize(size)
        win.center()
        win.isReleasedWhenClosed = false
        return win
    }

    /// Wraps a SwiftUI view in a native AppKit `NSGlassEffectView` on macOS 26+ (and enables
    /// `effectIsInteractive` on macOS 27.0+), preserving zero-overhead glass refraction for floating HUDs.
    public static func makePanelContent<Content: View>(
        rootView: Content,
        cornerRadius: CGFloat = 20,
        clearStyle: Bool = false,
        interactive: Bool = true,
        tintColor: NSColor? = nil
    ) -> NSView {
        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = clearStyle ? .clear : .regular
            glass.cornerRadius = cornerRadius
            glass.tintColor = tintColor
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = interactive
            }
            glass.contentView = hosting
            return glass
        }

        return hosting
    }

    /// Cleanly tears down `NSHostingController`, `NSToolbar`, `NSGlassEffectView`, and `NSHostingView`
    /// so closing any window releases 100% of bitmaps and view hierarchies immediately.
    public static func teardownContentView(of window: NSWindow) {
        if #available(macOS 26.0, *) {
            if let glass = window.contentView as? NSGlassEffectView {
                glass.contentView = nil
            }
        }
        window.toolbar = nil
        window.contentViewController = nil
        window.contentView = nil
    }
}

/// Authentic macOS 27 System Settings adaptive surface & highlight palette.
public enum AppleSettingsPalette {
    /// Clean pure white in Light Mode, refined charcoal `#1D1D1F` in Dark Mode.
    public static let detailCanvas = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.115, alpha: 1.0)
            : NSColor.white
    })

    /// Soft macOS 27 grouped card surface (`#F5F5F7` in Light Mode, `#2C2C2E` in Dark Mode).
    public static let cardFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.175, alpha: 1.0)
            : NSColor(calibratedRed: 0.961, green: 0.961, blue: 0.969, alpha: 1.0)
    })

    /// Ultra-subtle card hairline stroke.
    public static let cardStroke = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.06)
            : NSColor.black.withAlphaComponent(0.045)
    })

    /// Soft neutral gray selection pill matching macOS 27 System Settings sidebar.
    public static let sidebarSelectedFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.13)
            : NSColor.black.withAlphaComponent(0.085)
    })

    /// Subtle pointer hover tint for sidebar items.
    public static let sidebarHoverFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.06)
            : NSColor.black.withAlphaComponent(0.04)
    })

    /// Subtle search pill fill inside the sidebar.
    public static let searchPillFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.055)
    })
}

/// Native AppKit `NSVisualEffectView` bridge for authentic macOS translucent sidebar vibrancy.
public struct VisualEffectBackground: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .followsWindowActiveState
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material { nsView.material = material }
        if nsView.blendingMode != blendingMode { nsView.blendingMode = blendingMode }
        if nsView.state != state { nsView.state = state }
    }
}

/// Lightweight AppKit titlebar drag handle that invokes `window?.performDrag(with: event)` on mouseDown
/// so full-bleed transparent windows drag smoothly without interfering with sliders or buttons.
public struct TitlebarDragView: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        DragHostingNSView()
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragHostingNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// SwiftUI `GlassEffectContainer` wrapper so sibling Liquid Glass controls merge cleanly on the GPU on macOS 26+.
public struct LiquidGlassContainer<Content: View>: View {
    private let spacing: CGFloat?
    private let content: () -> Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Authentic macOS 27 System Settings flat-refined squircle (or circular) SF Symbol icon badge
/// without heavy/muddy drop shadows.
public struct AppleSettingsIconBadge: View {
    public let symbol: String
    public let color: Color
    public var size: CGFloat = 20
    public var isCircular: Bool = false

    public init(symbol: String, color: Color, size: CGFloat = 20, isCircular: Bool = false) {
        self.symbol = symbol
        self.color = color
        self.size = size
        self.isCircular = isCircular
    }

    public var body: some View {
        ZStack {
            if isCircular {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.95), color],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.95), color],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            Image(systemName: symbol)
                .font(.system(size: size * 0.54, weight: .semibold))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}

/// Signature macOS 27 System Settings top centered Hero Description Card.
public struct AppleSettingsHeroCard: View {
    public let symbol: String
    public let color: Color
    public let title: String
    public let subtitle: String

    public init(symbol: String, color: Color, title: String, subtitle: String) {
        self.symbol = symbol
        self.color = color
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        VStack(spacing: 8) {
            AppleSettingsIconBadge(symbol: symbol, color: color, size: 48)
                .padding(.bottom, 2)
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.primary)
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 24)
        .background(AppleSettingsPalette.cardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppleSettingsPalette.cardStroke, lineWidth: 0.5)
        )
    }
}

/// Lightweight macOS 27 System Settings grouped card container (zero NSTableView diffing lag).
public struct AppleSettingsCard<Content: View>: View {
    private let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    public var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppleSettingsPalette.cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AppleSettingsPalette.cardStroke, lineWidth: 0.5)
        )
    }
}

/// Generous 44pt+ macOS 27 Settings row with optional 24x24 flat icon badge, title/subtitle, and trailing control.
public struct AppleSettingsRow<Trailing: View>: View {
    private let title: String
    private let subtitle: String?
    private let symbol: String?
    private let iconColor: Color?
    private let iconSize: CGFloat
    private let trailing: () -> Trailing

    public init(
        _ title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        iconColor: Color? = nil,
        iconSize: CGFloat = 24,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.iconColor = iconColor
        self.iconSize = iconSize
        self.trailing = trailing
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let symbol, let iconColor {
                AppleSettingsIconBadge(symbol: symbol, color: iconColor, size: iconSize)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5))
                    .foregroundColor(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}

/// Subtle inset hairline divider between rows inside an `AppleSettingsCard`.
public struct AppleSettingsRowDivider: View {
    private let insetIcon: Bool

    public init(insetIcon: Bool = false) {
        self.insetIcon = insetIcon
    }

    public var body: some View {
        Divider()
            .opacity(0.45)
            .padding(.leading, insetIcon ? 50 : 14)
    }
}

/// Clean macOS 27 section header label placed subtly above an `AppleSettingsCard`.
public struct AppleSettingsSectionHeader: View {
    private let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, -6)
    }
}

/// Subtle footer caption beneath an `AppleSettingsCard`.
public struct AppleSettingsFooterText: View {
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.top, -4)
    }
}

/// Subtle adaptive macOS 26/27 studio canvas backdrop that extends naturally under Liquid Glass chrome.
public struct StudioCanvasBackdrop: View {
    public var isDark: Bool = false

    public init(isDark: Bool = false) {
        self.isDark = isDark
    }

    public var body: some View {
        Group {
            if isDark {
                LinearGradient(
                    colors: [
                        Color(red: 0.055, green: 0.058, blue: 0.075),
                        Color(red: 0.038, green: 0.040, blue: 0.055)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Color(nsColor: .underPageBackgroundColor)
            }
        }
        .liquidBackgroundExtension()
    }
}

public extension View {
    @ViewBuilder
    func liquidGlassSurface<S: Shape>(
        in shape: S,
        clear: Bool = false,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let tinted: Glass = tint != nil ? base.tint(tint) : base
            let styled: Glass = interactive ? tinted.interactive() : tinted
            self.glassEffect(styled, in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.16), lineWidth: 1))
        }
    }

    @ViewBuilder
    func liquidGlassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                if let tint {
                    self.buttonStyle(.glassProminent).tint(tint)
                } else {
                    self.buttonStyle(.glassProminent)
                }
            } else {
                if let tint {
                    self.buttonStyle(.glass).tint(tint)
                } else {
                    self.buttonStyle(.glass)
                }
            }
        } else {
            if prominent {
                if let tint {
                    self.buttonStyle(.borderedProminent).tint(tint)
                } else {
                    self.buttonStyle(.borderedProminent)
                }
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    func liquidScrollEdgeSoft() -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }

    @ViewBuilder
    func liquidBackgroundExtension() -> some View {
        if #available(macOS 26.0, *) {
            self.backgroundExtensionEffect()
        } else {
            self
        }
    }

    @ViewBuilder
    func concentricClip(fallbackRadius: CGFloat = 12) -> some View {
        if #available(macOS 26.0, *) {
            self.clipShape(ConcentricRectangle(corners: .concentric))
        } else {
            self.clipShape(RoundedRectangle(cornerRadius: fallbackRadius, style: .continuous))
        }
    }
}

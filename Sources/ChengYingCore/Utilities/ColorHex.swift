import AppKit
import CoreGraphics
import Foundation
import SwiftUI

public struct CodableColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }

    public init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)

        switch cleaned.count {
        case 6:
            self.red = Double((value >> 16) & 0xFF) / 255.0
            self.green = Double((value >> 8) & 0xFF) / 255.0
            self.blue = Double(value & 0xFF) / 255.0
            self.alpha = 1.0
        case 8:
            self.red = Double((value >> 24) & 0xFF) / 255.0
            self.green = Double((value >> 16) & 0xFF) / 255.0
            self.blue = Double((value >> 8) & 0xFF) / 255.0
            self.alpha = Double(value & 0xFF) / 255.0
        case 3:
            let r = (value >> 8) & 0xF
            let g = (value >> 4) & 0xF
            let b = value & 0xF
            self.red = Double(r * 17) / 255.0
            self.green = Double(g * 17) / 255.0
            self.blue = Double(b * 17) / 255.0
            self.alpha = 1.0
        default:
            self.red = 0.145
            self.green = 0.388
            self.blue = 0.922
            self.alpha = 1.0
        }
    }

    public init(nsColor: NSColor) {
        let rgb = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.red = Double(rgb.redComponent)
        self.green = Double(rgb.greenComponent)
        self.blue = Double(rgb.blueComponent)
        self.alpha = Double(rgb.alphaComponent)
    }

    public var cgColor: CGColor {
        CGColor(
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)]
        ) ?? CGColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    public var hexString: String {
        let r = Int(round(red * 255))
        let g = Int(round(green * 255))
        let b = Int(round(blue * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public var hexWithAlphaString: String {
        let r = Int(round(red * 255))
        let g = Int(round(green * 255))
        let b = Int(round(blue * 255))
        let a = Int(round(alpha * 255))
        return String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }

    public func withAlpha(_ newAlpha: Double) -> CodableColor {
        CodableColor(red: red, green: green, blue: blue, alpha: newAlpha)
    }

    public var relativeLuminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    public var contrastingForeground: CodableColor {
        relativeLuminance > 0.58 ? .black : .white
    }

    // ChengYing signature palette
    public static let accentBlue = CodableColor(hex: "#2563EB")
    public static let red = CodableColor(hex: "#EF4444")
    public static let orange = CodableColor(hex: "#F97316")
    public static let yellow = CodableColor(hex: "#FACC15")
    public static let green = CodableColor(hex: "#22C55E")
    public static let teal = CodableColor(hex: "#14B8A6")
    public static let cyan = CodableColor(hex: "#06B6D4")
    public static let indigo = CodableColor(hex: "#6366F1")
    public static let purple = CodableColor(hex: "#A855F7")
    public static let pink = CodableColor(hex: "#EC4899")
    public static let white = CodableColor(hex: "#FFFFFF")
    public static let black = CodableColor(hex: "#111827")
    public static let slate = CodableColor(hex: "#64748B")
    public static let clear = CodableColor(red: 0, green: 0, blue: 0, alpha: 0)

    public static let defaultAnnotationPalette: [CodableColor] = [
        .red, .orange, .yellow, .green, .accentBlue, .purple, .pink, .white, .black,
        .cyan, .teal, .indigo, .slate
    ]

    /// 18 plain colors (2x9 grid) matching ChengYing's Background Tool plain color palette.
    public static let backgroundPlainPalette: [CodableColor] = [
        // Row 1: Light & pastel tones
        CodableColor(hex: "#FFFFFF"),
        CodableColor(hex: "#F8FAFC"),
        CodableColor(hex: "#F1F5F9"),
        CodableColor(hex: "#E2E8F0"),
        CodableColor(hex: "#FEE2E2"),
        CodableColor(hex: "#FFEDD5"),
        CodableColor(hex: "#FEF9C3"),
        CodableColor(hex: "#DCFCE7"),
        CodableColor(hex: "#DBEAFE"),
        // Row 2: Rich & dark tones
        CodableColor(hex: "#09090B"),
        CodableColor(hex: "#18181B"),
        CodableColor(hex: "#1E293B"),
        CodableColor(hex: "#334155"),
        CodableColor(hex: "#EF4444"),
        CodableColor(hex: "#F97316"),
        CodableColor(hex: "#EAB308"),
        CodableColor(hex: "#2563EB"),
        CodableColor(hex: "#7C3AED")
    ]
}

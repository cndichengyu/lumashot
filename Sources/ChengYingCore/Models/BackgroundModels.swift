import CoreGraphics
import Foundation

public enum BackgroundKind: String, Codable, CaseIterable, Sendable {
    case none
    case gradient
    case wallpaper
    case blurred
    case solid
    case customImage
}

public enum BackgroundAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case topLeft, top, topRight
    case left, center, right
    case bottomLeft, bottom, bottomRight

    public var id: String { rawValue }

    public var horizontalFactor: CGFloat {
        switch self {
        case .topLeft, .left, .bottomLeft: return 0.0
        case .top, .center, .bottom: return 0.5
        case .topRight, .right, .bottomRight: return 1.0
        }
    }

    public var verticalFactor: CGFloat {
        switch self {
        case .topLeft, .top, .topRight: return 0.0
        case .left, .center, .right: return 0.5
        case .bottomLeft, .bottom, .bottomRight: return 1.0
        }
    }
}

public struct GradientDefinition: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let colors: [CodableColor]
    /// Angle in degrees (0 = left-to-right, 45 = diagonal, 90 = top-to-bottom).
    public let angleDegrees: Double
    /// Optional accent glow color painted as radial mesh highlight.
    public let accentGlow: CodableColor?

    public init(id: String, name: String, colors: [CodableColor], angleDegrees: Double = 135, accentGlow: CodableColor? = nil) {
        self.id = id
        self.name = name
        self.colors = colors
        self.angleDegrees = angleDegrees
        self.accentGlow = accentGlow
    }
}

public struct WallpaperDefinition: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let baseColors: [CodableColor]
    public let ribbonColors: [CodableColor]
    public let isBlurredVariant: Bool

    public init(
        id: String,
        name: String,
        baseColors: [CodableColor],
        ribbonColors: [CodableColor],
        isBlurredVariant: Bool = false
    ) {
        self.id = id
        self.name = name
        self.baseColors = baseColors
        self.ribbonColors = ribbonColors
        self.isBlurredVariant = isBlurredVariant
    }
}

public struct BackgroundConfiguration: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var kind: BackgroundKind
    public var gradientID: String
    public var wallpaperID: String
    public var solidColor: CodableColor
    public var customImagePath: String?
    public var padding: CGFloat
    public var inset: CGFloat
    public var insetColor: CodableColor?
    public var autoBalance: Bool
    public var shadowIntensity: Double
    public var cornerRadius: CGFloat
    public var aspectRatio: AspectRatioPreset
    public var alignment: BackgroundAlignment

    public init(
        enabled: Bool = false,
        kind: BackgroundKind = .gradient,
        gradientID: String = BackgroundCatalog.gradients[0].id,
        wallpaperID: String = BackgroundCatalog.wallpapers[0].id,
        solidColor: CodableColor = CodableColor(hex: "#E2E8F0"),
        customImagePath: String? = nil,
        padding: CGFloat = 64,
        inset: CGFloat = 0,
        insetColor: CodableColor? = nil,
        autoBalance: Bool = true,
        shadowIntensity: Double = 0.42,
        cornerRadius: CGFloat = 14,
        aspectRatio: AspectRatioPreset = .free,
        alignment: BackgroundAlignment = .center
    ) {
        self.enabled = enabled
        self.kind = kind
        self.gradientID = gradientID
        self.wallpaperID = wallpaperID
        self.solidColor = solidColor
        self.customImagePath = customImagePath
        self.padding = padding
        self.inset = inset
        self.insetColor = insetColor
        self.autoBalance = autoBalance
        self.shadowIntensity = shadowIntensity
        self.cornerRadius = cornerRadius
        self.aspectRatio = aspectRatio
        self.alignment = alignment
    }
}

public struct BackgroundPreset: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var configuration: BackgroundConfiguration

    public init(id: UUID = UUID(), name: String, configuration: BackgroundConfiguration) {
        self.id = id
        self.name = name
        self.configuration = configuration
    }
}

/// 20 hand-picked vibrant gradients, 6 procedural macOS wallpapers, 3 blurred tiles, and default brand presets.
public enum BackgroundCatalog {
    public static let gradients: [GradientDefinition] = [
        GradientDefinition(id: "g01", name: "钴蓝光晕", colors: [CodableColor(hex: "#2563EB"), CodableColor(hex: "#4F46E5"), CodableColor(hex: "#7C3AED")], angleDegrees: 135, accentGlow: CodableColor(hex: "#38BDF8")),
        GradientDefinition(id: "g02", name: "珊瑚落日", colors: [CodableColor(hex: "#FF6B6B"), CodableColor(hex: "#FF8E53"), CodableColor(hex: "#FFC371")], angleDegrees: 125, accentGlow: CodableColor(hex: "#F43F5E")),
        GradientDefinition(id: "g03", name: "薄荷极光", colors: [CodableColor(hex: "#0EA5E9"), CodableColor(hex: "#14B8A6"), CodableColor(hex: "#22C55E")], angleDegrees: 140, accentGlow: CodableColor(hex: "#A7F3D0")),
        GradientDefinition(id: "g04", name: "莓果暮色", colors: [CodableColor(hex: "#EC4899"), CodableColor(hex: "#8B5CF6"), CodableColor(hex: "#3B82F6")], angleDegrees: 130, accentGlow: CodableColor(hex: "#F472B6")),
        GradientDefinition(id: "g05", name: "曜石靛蓝", colors: [CodableColor(hex: "#09090B"), CodableColor(hex: "#1E1B4B"), CodableColor(hex: "#312E81")], angleDegrees: 145, accentGlow: CodableColor(hex: "#2563EB")),
        GradientDefinition(id: "g06", name: "冰雾浅蓝", colors: [CodableColor(hex: "#E0F2FE"), CodableColor(hex: "#DBEAFE"), CodableColor(hex: "#EDE9FE")], angleDegrees: 135, accentGlow: CodableColor(hex: "#FFFFFF")),
        GradientDefinition(id: "g07", name: "蜜桃粉霞", colors: [CodableColor(hex: "#FDE68A"), CodableColor(hex: "#FCA5A5"), CodableColor(hex: "#F9A8D4")], angleDegrees: 120, accentGlow: CodableColor(hex: "#FEF3C7")),
        GradientDefinition(id: "g08", name: "深海蔚蓝", colors: [CodableColor(hex: "#0F172A"), CodableColor(hex: "#1D4ED8"), CodableColor(hex: "#06B6D4")], angleDegrees: 135, accentGlow: CodableColor(hex: "#67E8F9")),
        GradientDefinition(id: "g09", name: "翡翠黄昏", colors: [CodableColor(hex: "#064E3B"), CodableColor(hex: "#059669"), CodableColor(hex: "#34D399")], angleDegrees: 130, accentGlow: CodableColor(hex: "#6EE7B7")),
        GradientDefinition(id: "g10", name: "绯红鎏金", colors: [CodableColor(hex: "#991B1B"), CodableColor(hex: "#EA580C"), CodableColor(hex: "#FACC15")], angleDegrees: 135, accentGlow: CodableColor(hex: "#FB923C")),
        GradientDefinition(id: "g11", name: "薰衣草丝绸", colors: [CodableColor(hex: "#C4B5FD"), CodableColor(hex: "#A5B4FC"), CodableColor(hex: "#93C5FD")], angleDegrees: 140, accentGlow: CodableColor(hex: "#F5D0FE")),
        GradientDefinition(id: "g12", name: "赛博霓虹", colors: [CodableColor(hex: "#111827"), CodableColor(hex: "#7C3AED"), CodableColor(hex: "#EC4899")], angleDegrees: 135, accentGlow: CodableColor(hex: "#22D3EE")),
        GradientDefinition(id: "g13", name: "暖砂极简", colors: [CodableColor(hex: "#F5F5F4"), CodableColor(hex: "#E7E5E4"), CodableColor(hex: "#D6D3D1")], angleDegrees: 150, accentGlow: CodableColor(hex: "#FEF3C7")),
        GradientDefinition(id: "g14", name: "午夜岩灰", colors: [CodableColor(hex: "#0F172A"), CodableColor(hex: "#1E293B"), CodableColor(hex: "#334155")], angleDegrees: 135, accentGlow: CodableColor(hex: "#60A5FA")),
        GradientDefinition(id: "g15", name: "热带青柠", colors: [CodableColor(hex: "#84CC16"), CodableColor(hex: "#10B981"), CodableColor(hex: "#06B6D4")], angleDegrees: 125, accentGlow: CodableColor(hex: "#FEF08A")),
        GradientDefinition(id: "g16", name: "玫瑰石英", colors: [CodableColor(hex: "#FFE4E6"), CodableColor(hex: "#FBCFE8"), CodableColor(hex: "#DDD6FE")], angleDegrees: 135, accentGlow: CodableColor(hex: "#FFFFFF")),
        GradientDefinition(id: "g17", name: "皇家蓝宝石", colors: [CodableColor(hex: "#1E3A8A"), CodableColor(hex: "#2563EB"), CodableColor(hex: "#60A5FA")], angleDegrees: 130, accentGlow: CodableColor(hex: "#93C5FD")),
        GradientDefinition(id: "g18", name: "琥珀影棚", colors: [CodableColor(hex: "#78350F"), CodableColor(hex: "#D97706"), CodableColor(hex: "#FBBF24")], angleDegrees: 140, accentGlow: CodableColor(hex: "#FDE68A")),
        GradientDefinition(id: "g19", name: "北欧晴空", colors: [CodableColor(hex: "#38BDF8"), CodableColor(hex: "#818CF8"), CodableColor(hex: "#C084FC")], angleDegrees: 135, accentGlow: CodableColor(hex: "#E0F2FE")),
        GradientDefinition(id: "g20", name: "碳黑石墨", colors: [CodableColor(hex: "#18181B"), CodableColor(hex: "#27272A"), CodableColor(hex: "#3F3F46")], angleDegrees: 145, accentGlow: CodableColor(hex: "#A1A1AA"))
    ]

    public static let wallpapers: [WallpaperDefinition] = [
        WallpaperDefinition(
            id: "w_sonoma",
            name: "索诺玛地平线",
            baseColors: [CodableColor(hex: "#0B1D3A"), CodableColor(hex: "#1D4ED8"), CodableColor(hex: "#FB923C")],
            ribbonColors: [CodableColor(hex: "#38BDF8"), CodableColor(hex: "#F472B6"), CodableColor(hex: "#FDE047")]
        ),
        WallpaperDefinition(
            id: "w_ventura",
            name: "文图拉盛放",
            baseColors: [CodableColor(hex: "#0F172A"), CodableColor(hex: "#1E40AF"), CodableColor(hex: "#3B82F6")],
            ribbonColors: [CodableColor(hex: "#F97316"), CodableColor(hex: "#FB7185"), CodableColor(hex: "#FACC15")]
        ),
        WallpaperDefinition(
            id: "w_sequoia",
            name: "红杉晨雾",
            baseColors: [CodableColor(hex: "#052E16"), CodableColor(hex: "#0D9488"), CodableColor(hex: "#38BDF8")],
            ribbonColors: [CodableColor(hex: "#34D399"), CodableColor(hex: "#A7F3D0"), CodableColor(hex: "#93C5FD")]
        ),
        WallpaperDefinition(
            id: "w_monterey",
            name: "蒙特雷紫浪",
            baseColors: [CodableColor(hex: "#1E1B4B"), CodableColor(hex: "#6D28D9"), CodableColor(hex: "#DB2777")],
            ribbonColors: [CodableColor(hex: "#A855F7"), CodableColor(hex: "#EC4899"), CodableColor(hex: "#60A5FA")]
        ),
        WallpaperDefinition(
            id: "w_studio_light",
            name: "纯净玻璃",
            baseColors: [CodableColor(hex: "#F8FAFC"), CodableColor(hex: "#E0E7FF"), CodableColor(hex: "#DBEAFE")],
            ribbonColors: [CodableColor(hex: "#60A5FA"), CodableColor(hex: "#C084FC"), CodableColor(hex: "#F9A8D4")]
        ),
        WallpaperDefinition(
            id: "w_tahoe",
            name: "太浩暮光",
            baseColors: [CodableColor(hex: "#020617"), CodableColor(hex: "#1E3A8A"), CodableColor(hex: "#0E7490")],
            ribbonColors: [CodableColor(hex: "#22D3EE"), CodableColor(hex: "#818CF8"), CodableColor(hex: "#F43F5E")]
        )
    ]

    public static let blurredWallpapers: [WallpaperDefinition] = [
        WallpaperDefinition(
            id: "b_cobalt",
            name: "磨砂钴蓝",
            baseColors: [CodableColor(hex: "#1E3A8A"), CodableColor(hex: "#3B82F6"), CodableColor(hex: "#93C5FD")],
            ribbonColors: [CodableColor(hex: "#38BDF8"), CodableColor(hex: "#C4B5FD")],
            isBlurredVariant: true
        ),
        WallpaperDefinition(
            id: "b_sunset",
            name: "磨砂晚霞",
            baseColors: [CodableColor(hex: "#BE185D"), CodableColor(hex: "#FB923C"), CodableColor(hex: "#FDE68A")],
            ribbonColors: [CodableColor(hex: "#F472B6"), CodableColor(hex: "#FBBF24")],
            isBlurredVariant: true
        ),
        WallpaperDefinition(
            id: "b_emerald",
            name: "磨砂极光",
            baseColors: [CodableColor(hex: "#065F46"), CodableColor(hex: "#0EA5E9"), CodableColor(hex: "#6366F1")],
            ribbonColors: [CodableColor(hex: "#34D399"), CodableColor(hex: "#818CF8")],
            isBlurredVariant: true
        )
    ]

    public static func gradient(for id: String) -> GradientDefinition {
        gradients.first(where: { $0.id == id }) ?? gradients[0]
    }

    public static func wallpaper(for id: String) -> WallpaperDefinition {
        (wallpapers + blurredWallpapers).first(where: { $0.id == id }) ?? wallpapers[0]
    }

    public static let defaultPresets: [BackgroundPreset] = [
        BackgroundPreset(
            name: "品牌预设",
            configuration: BackgroundConfiguration(
                enabled: true,
                kind: .gradient,
                gradientID: "g01",
                padding: 72,
                inset: 12,
                autoBalance: true,
                shadowIntensity: 0.48,
                cornerRadius: 16,
                aspectRatio: .free,
                alignment: .center
            )
        ),
        BackgroundPreset(
            name: "极简纯净",
            configuration: BackgroundConfiguration(
                enabled: true,
                kind: .gradient,
                gradientID: "g06",
                padding: 64,
                inset: 8,
                autoBalance: true,
                shadowIntensity: 0.30,
                cornerRadius: 14,
                aspectRatio: .free,
                alignment: .center
            )
        ),
        BackgroundPreset(
            name: "社交 16:9",
            configuration: BackgroundConfiguration(
                enabled: true,
                kind: .gradient,
                gradientID: "g04",
                padding: 80,
                inset: 10,
                autoBalance: true,
                shadowIntensity: 0.55,
                cornerRadius: 18,
                aspectRatio: .ratio16x9,
                alignment: .center
            )
        ),
        BackgroundPreset(
            name: "暗黑演播室",
            configuration: BackgroundConfiguration(
                enabled: true,
                kind: .gradient,
                gradientID: "g05",
                padding: 76,
                inset: 6,
                autoBalance: true,
                shadowIntensity: 0.65,
                cornerRadius: 16,
                aspectRatio: .free,
                alignment: .center
            )
        )
    ]
}

import CoreGraphics
import Foundation

public enum AnnotationTool: String, Codable, CaseIterable, Identifiable, Sendable {
    case select
    case crop
    case rectangle
    case filledRectangle
    case ellipse
    case line
    case arrow
    case text
    case pixelate
    case blur
    case spotlight
    case counter
    case highlighter
    case pencil

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .select: return "选择"
        case .crop: return "裁剪"
        case .rectangle: return "矩形"
        case .filledRectangle: return "填充矩形"
        case .ellipse: return "椭圆"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .text: return "文字"
        case .pixelate: return "马赛克"
        case .blur: return "模糊"
        case .spotlight: return "聚光灯"
        case .counter: return "序号"
        case .highlighter: return "荧光笔"
        case .pencil: return "画笔"
        }
    }

    public var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .rectangle: return "rectangle"
        case .filledRectangle: return "rectangle.fill"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .text: return "textformat"
        case .pixelate: return "checkerboard.rectangle"
        case .blur: return "drop.halffull"
        case .spotlight: return "sun.max.circle"
        case .counter: return "1.circle.fill"
        case .highlighter: return "highlighter"
        case .pencil: return "pencil.tip"
        }
    }

    public var shortcutKey: String {
        switch self {
        case .select: return "V"
        case .crop: return "C"
        case .rectangle: return "R"
        case .filledRectangle: return "F"
        case .ellipse: return "O"
        case .line: return "L"
        case .arrow: return "A"
        case .text: return "T"
        case .pixelate: return "P"
        case .blur: return "B"
        case .spotlight: return "S"
        case .counter: return "N"
        case .highlighter: return "H"
        case .pencil: return "D"
        }
    }

    /// The 12 primary annotation toolbar tools.
    public static let centerToolbarTools: [AnnotationTool] = [
        .select, .rectangle, .filledRectangle, .ellipse, .line, .arrow,
        .text, .pixelate, .blur, .spotlight, .counter, .highlighter, .pencil
    ]
}

public enum ArrowStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard
    case tapered
    case openChevron
    case curved

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "标准箭头"
        case .tapered: return "渐变箭头"
        case .openChevron: return "折线箭头"
        case .curved: return "弯曲箭头"
        }
    }
}

/// 7 predefined text annotation styles.
public enum TextAnnotationStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case plain
    case softShadow
    case filledPill
    case outlinedStroke
    case glassBadge
    case boldCallout
    case minimalUnderline

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .plain: return "纯文字"
        case .softShadow: return "柔和阴影"
        case .filledPill: return "实心胶囊"
        case .outlinedStroke: return "白边描边"
        case .glassBadge: return "毛玻璃标签"
        case .boldCallout: return "粗框标注"
        case .minimalUnderline: return "下划线"
        }
    }
}

public enum BlurMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case smooth
    case secure

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .smooth: return "平滑"
        case .secure: return "安全"
        }
    }
}

public enum AnnotationLayerKind: String, Codable, Sendable {
    case rectangle
    case filledRectangle
    case ellipse
    case line
    case arrow
    case text
    case pixelate
    case blur
    case spotlight
    case counter
    case highlighter
    case pencil
    case image
}

/// A single vector, redaction, or embedded image annotation layer stored in top-left image-pixel coordinates.
public struct AnnotationLayer: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: AnnotationLayerKind
    /// Primary bounding rect in top-left canvas coordinates.
    public var rect: CGRect
    /// Start/end points for lines, arrows, and counters with pointer tails.
    public var startPoint: CGPoint
    public var endPoint: CGPoint
    /// Quadratic Bezier control point for curved arrows.
    public var controlPoint: CGPoint?
    /// Freehand stroke points for pencil and highlighter tools.
    public var points: [CGPoint]

    public var color: CodableColor
    public var strokeWidth: CGFloat
    public var cornerRadius: CGFloat
    public var opacity: Double

    // Arrow options
    public var arrowStyle: ArrowStyle

    // Text options
    public var text: String
    public var fontSize: CGFloat
    public var fontName: String
    public var textStyle: TextAnnotationStyle

    // Redaction options
    public var blurMode: BlurMode
    public var redactionIntensity: Double
    public var randomizePixelate: Bool
    public var randomSeed: UInt64

    // Counter options
    public var counterNumber: Int
    public var counterHasPointer: Bool

    // Pencil smoothing
    public var smoothFreehand: Bool

    // Combined embedded image layer (for dragging extra screenshots into Annotate)
    public var embeddedImagePNGData: Data?

    public init(
        id: UUID = UUID(),
        kind: AnnotationLayerKind,
        rect: CGRect = .zero,
        startPoint: CGPoint = .zero,
        endPoint: CGPoint = .zero,
        controlPoint: CGPoint? = nil,
        points: [CGPoint] = [],
        color: CodableColor = .red,
        strokeWidth: CGFloat = 4.0,
        cornerRadius: CGFloat = 8.0,
        opacity: Double = 1.0,
        arrowStyle: ArrowStyle = .standard,
        text: String = "文字",
        fontSize: CGFloat = 30.0,
        fontName: String = "SF Pro Display",
        textStyle: TextAnnotationStyle = .filledPill,
        blurMode: BlurMode = .smooth,
        redactionIntensity: Double = 0.65,
        randomizePixelate: Bool = true,
        randomSeed: UInt64 = 42,
        counterNumber: Int = 1,
        counterHasPointer: Bool = false,
        smoothFreehand: Bool = true,
        embeddedImagePNGData: Data? = nil
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.controlPoint = controlPoint
        self.points = points
        self.color = color
        self.strokeWidth = strokeWidth
        self.cornerRadius = cornerRadius
        self.opacity = opacity
        self.arrowStyle = arrowStyle
        self.text = text
        self.fontSize = fontSize
        self.fontName = fontName
        self.textStyle = textStyle
        self.blurMode = blurMode
        self.redactionIntensity = redactionIntensity
        self.randomizePixelate = randomizePixelate
        self.randomSeed = randomSeed
        self.counterNumber = counterNumber
        self.counterHasPointer = counterHasPointer
        self.smoothFreehand = smoothFreehand
        self.embeddedImagePNGData = embeddedImagePNGData
    }

    /// Computes a hit-testable bounding box in top-left canvas coordinates.
    public var boundingBox: CGRect {
        switch kind {
        case .line, .arrow:
            var xs = [startPoint.x, endPoint.x]
            var ys = [startPoint.y, endPoint.y]
            if let cp = controlPoint {
                xs.append(cp.x)
                ys.append(cp.y)
            }
            let minX = (xs.min() ?? 0) - max(strokeWidth * 2, 12)
            let maxX = (xs.max() ?? 0) + max(strokeWidth * 2, 12)
            let minY = (ys.min() ?? 0) - max(strokeWidth * 2, 12)
            let maxY = (ys.max() ?? 0) + max(strokeWidth * 2, 12)
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        case .pencil, .highlighter:
            guard !points.isEmpty else { return rect }
            let minX = points.map(\.x).min()! - strokeWidth * 2
            let maxX = points.map(\.x).max()! + strokeWidth * 2
            let minY = points.map(\.y).min()! - strokeWidth * 2
            let maxY = points.map(\.y).max()! + strokeWidth * 2
            return CGRect(x: minX, y: minY, width: max(maxX - minX, 16), height: max(maxY - minY, 16))
        default:
            return rect.standardized
        }
    }

    /// Translates the layer by `(dx, dy)` in canvas space.
    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        rect = rect.offsetBy(dx: dx, dy: dy)
        startPoint = CGPoint(x: startPoint.x + dx, y: startPoint.y + dy)
        endPoint = CGPoint(x: endPoint.x + dx, y: endPoint.y + dy)
        if let cp = controlPoint {
            controlPoint = CGPoint(x: cp.x + dx, y: cp.y + dy)
        }
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }
}

public struct ImageTransform: Codable, Equatable, Sendable {
    /// Clockwise 90-degree increments (0, 1, 2, 3).
    public var rotation90Steps: Int
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    /// Optional explicit output pixel size before background padding.
    public var resizeWidth: Int?
    public var resizeHeight: Int?

    public init(
        rotation90Steps: Int = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        resizeWidth: Int? = nil,
        resizeHeight: Int? = nil
    ) {
        self.rotation90Steps = ((rotation90Steps % 4) + 4) % 4
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.resizeWidth = resizeWidth
        self.resizeHeight = resizeHeight
    }

    public var isIdentity: Bool {
        rotation90Steps == 0 && !flipHorizontal && !flipVertical && resizeWidth == nil && resizeHeight == nil
    }
}

/// Editable `.chengying` project document format preserving base image, transforms, background, and all annotations.
public struct ChengYingProject: Codable, Equatable, Sendable {
    public static let formatVersion = 1
    public static let fileExtension = "chengying"

    public var version: Int
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var baseImagePNGData: Data
    public var cropRect: CGRect?
    public var transform: ImageTransform
    public var background: BackgroundConfiguration
    public var layers: [AnnotationLayer]

    public init(
        id: UUID = UUID(),
        title: String = "澄影工程",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        baseImagePNGData: Data,
        cropRect: CGRect? = nil,
        transform: ImageTransform = ImageTransform(),
        background: BackgroundConfiguration = BackgroundConfiguration(),
        layers: [AnnotationLayer] = []
    ) {
        self.version = Self.formatVersion
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.baseImagePNGData = baseImagePNGData
        self.cropRect = cropRect
        self.transform = transform
        self.background = background
        self.layers = layers
    }
}

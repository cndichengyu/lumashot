import AppKit
import CoreGraphics
import CoreImage
import Foundation

public enum AnnotationRenderer {
    /// Applies crop, rotation, flip, resize, annotations, and optional background framing to produce the final CGImage.
    public static func render(
        baseImage: CGImage,
        cropRect: CGRect? = nil,
        transform: ImageTransform = ImageTransform(),
        layers: [AnnotationLayer] = [],
        background: BackgroundConfiguration = BackgroundConfiguration()
    ) -> CGImage? {
        autoreleasepool {
            guard var working = applyCropAndTransform(to: baseImage, cropRect: cropRect, transform: transform) else {
                return nil
            }

            if !layers.isEmpty {
                if let annotated = renderLayers(layers, onto: working) {
                    working = annotated
                }
            }

            if background.enabled && background.kind != .none {
                return BackgroundRenderer.composite(foreground: working, configuration: background)
            }

            return working
        }
    }

    /// Applies crop (in top-left coordinates), 90° rotation steps, horizontal/vertical flips, and optional resize.
    public static func applyCropAndTransform(
        to image: CGImage,
        cropRect: CGRect?,
        transform: ImageTransform
    ) -> CGImage? {
        var current = image

        // 1. Crop (top-left coordinates match CGImage.cropping(to:))
        if let cropRect {
            let fullBounds = CGRect(x: 0, y: 0, width: current.width, height: current.height)
            let clamped = cropRect.standardized.intersection(fullBounds).integral
            if !clamped.isNull && clamped.width >= 2 && clamped.height >= 2 {
                if let cropped = current.cropping(to: clamped) {
                    current = cropped
                }
            }
        }

        // 2. Rotation & Flip
        let steps = ((transform.rotation90Steps % 4) + 4) % 4
        if steps != 0 || transform.flipHorizontal || transform.flipVertical {
            let swapped = (steps == 1 || steps == 3)
            let outW = swapped ? current.height : current.width
            let outH = swapped ? current.width : current.height
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

            if let ctx = CGContext(
                data: nil,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.interpolationQuality = .high
                ctx.translateBy(x: CGFloat(outW) * 0.5, y: CGFloat(outH) * 0.5)
                if transform.flipHorizontal { ctx.scaleBy(x: -1, y: 1) }
                if transform.flipVertical { ctx.scaleBy(x: 1, y: -1) }
                // Clockwise rotation in CGContext (Y-up) is negative angle
                ctx.rotate(by: -CGFloat(steps) * (.pi / 2.0))
                let drawRect = CGRect(
                    x: -CGFloat(current.width) * 0.5,
                    y: -CGFloat(current.height) * 0.5,
                    width: CGFloat(current.width),
                    height: CGFloat(current.height)
                )
                ctx.draw(current, in: drawRect)
                if let transformed = ctx.makeImage() {
                    current = transformed
                }
            }
        }

        // 3. Resize
        if let rw = transform.resizeWidth, let rh = transform.resizeHeight, rw > 0, rh > 0,
           (rw != current.width || rh != current.height) {
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: nil,
                width: rw,
                height: rh,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.interpolationQuality = .high
                ctx.draw(current, in: CGRect(x: 0, y: 0, width: rw, height: rh))
                if let resized = ctx.makeImage() {
                    current = resized
                }
            }
        }

        return current
    }

    /// Renders all annotation layers onto `baseImage` using top-left coordinate space for layer geometry.
    public static func renderLayers(_ layers: [AnnotationLayer], onto baseImage: CGImage) -> CGImage? {
        let width = baseImage.width
        let height = baseImage.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.draw(baseImage, in: fullRect)

        // Pass 1: Combined embedded images first (so annotations can sit on top)
        for layer in layers where layer.kind == .image {
            drawEmbeddedImage(layer, in: ctx, canvasHeight: CGFloat(height))
        }

        // Pass 2: Redaction layers (pixelate & blur) sampled against current composite snapshot
        let redactionLayers = layers.filter { $0.kind == .pixelate || $0.kind == .blur }
        if !redactionLayers.isEmpty, let snapshot = ctx.makeImage() {
            for layer in redactionLayers {
                drawRedaction(layer, sourceImage: snapshot, in: ctx, canvasHeight: CGFloat(height))
            }
        }

        // Pass 3: Spotlight layers (combined cutout veil)
        let spotlights = layers.filter { $0.kind == .spotlight }
        if !spotlights.isEmpty {
            drawSpotlights(spotlights, in: ctx, canvasSize: CGSize(width: width, height: height))
        }

        // Pass 4: Vector shapes, arrows, highlighter, pencil, text, counters in z-order
        for layer in layers {
            switch layer.kind {
            case .image, .pixelate, .blur, .spotlight:
                continue
            case .rectangle:
                drawRectangle(layer, filled: false, in: ctx, canvasHeight: CGFloat(height))
            case .filledRectangle:
                drawRectangle(layer, filled: true, in: ctx, canvasHeight: CGFloat(height))
            case .ellipse:
                drawEllipse(layer, in: ctx, canvasHeight: CGFloat(height))
            case .line:
                drawLine(layer, in: ctx, canvasHeight: CGFloat(height))
            case .arrow:
                drawArrow(layer, in: ctx, canvasHeight: CGFloat(height))
            case .highlighter:
                drawHighlighter(layer, in: ctx, canvasHeight: CGFloat(height))
            case .pencil:
                drawPencil(layer, in: ctx, canvasHeight: CGFloat(height))
            case .text:
                drawText(layer, in: ctx, canvasHeight: CGFloat(height))
            case .counter:
                drawCounter(layer, in: ctx, canvasHeight: CGFloat(height))
            }
        }

        return ctx.makeImage()
    }

    // MARK: - Layer Renderers

    private static func drawEmbeddedImage(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        guard let data = layer.embeddedImagePNGData,
              let nsImage = NSImage(data: data),
              let cg = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        let cgRect = CoordinateConverter.topLeftToBottomLeft(rect: layer.rect.standardized, canvasHeight: canvasHeight)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))
        let radius = min(layer.cornerRadius, min(cgRect.width, cgRect.height) * 0.45)
        if radius > 0 {
            let path = CGPath(roundedRect: cgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.clip()
        }
        ctx.draw(cg, in: cgRect)
        ctx.restoreGState()
    }

    private static func drawRedaction(
        _ layer: AnnotationLayer,
        sourceImage: CGImage,
        in ctx: CGContext,
        canvasHeight: CGFloat
    ) {
        let topLeftRect = layer.rect.standardized.intersection(
            CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
        ).integral
        guard !topLeftRect.isNull, topLeftRect.width >= 2, topLeftRect.height >= 2 else { return }
        guard let cropped = sourceImage.cropping(to: topLeftRect) else { return }

        let destRect = CoordinateConverter.topLeftToBottomLeft(rect: topLeftRect, canvasHeight: canvasHeight)
        let renderedPatch: CGImage?

        if layer.kind == .pixelate {
            let blockSize = max(6, Int(round(8 + layer.redactionIntensity * 26)))
            renderedPatch = makePixelatedImage(
                from: cropped,
                blockSize: blockSize,
                randomize: layer.randomizePixelate,
                seed: layer.randomSeed
            )
        } else {
            let radius = CGFloat(6 + layer.redactionIntensity * 28)
            renderedPatch = makeBlurredImage(from: cropped, radius: radius, mode: layer.blurMode)
        }

        if let patch = renderedPatch {
            ctx.saveGState()
            let r = min(layer.cornerRadius, min(destRect.width, destRect.height) * 0.35)
            if r > 0 {
                let path = CGPath(roundedRect: destRect, cornerWidth: r, cornerHeight: r, transform: nil)
                ctx.addPath(path)
                ctx.clip()
            }
            ctx.draw(patch, in: destRect)
            ctx.restoreGState()
        }
    }

    /// Generates a pixelated redaction patch with optional ChengYing-style block randomization
    /// so neighboring blocks are shuffled and jittered to prevent OCR/AI de-pixelation attacks.
    public static func makePixelatedImage(
        from image: CGImage,
        blockSize: Int,
        randomize: Bool,
        seed: UInt64
    ) -> CGImage? {
        let w = image.width
        let h = image.height
        let b = max(4, blockSize)
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let cols = (w + b - 1) / b
        let rows = (h + b - 1) / b
        var blockColors = [(UInt8, UInt8, UInt8, UInt8)](repeating: (0, 0, 0, 255), count: cols * rows)

        for row in 0..<rows {
            for col in 0..<cols {
                let startX = col * b
                let endX = min(w, startX + b)
                let startY = row * b
                let endY = min(h, startY + b)
                var r = 0, g = 0, bl = 0, a = 0, count = 0
                for y in startY..<endY {
                    for x in startX..<endX {
                        let idx = (y * w + x) * 4
                        r += Int(pixels[idx])
                        g += Int(pixels[idx + 1])
                        bl += Int(pixels[idx + 2])
                        a += Int(pixels[idx + 3])
                        count += 1
                    }
                }
                if count > 0 {
                    blockColors[row * cols + col] = (
                        UInt8(r / count),
                        UInt8(g / count),
                        UInt8(bl / count),
                        UInt8(a / count)
                    )
                }
            }
        }

        if randomize && blockColors.count > 1 {
            // Deterministic LCG PRNG for reproducible tests & consistent redraws
            var state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
            func nextRand() -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return state
            }

            // Local neighborhood swap + slight color jitter to destroy character silhouette
            for row in 0..<rows {
                for col in 0..<cols {
                    let dr = Int(nextRand() % 3) - 1
                    let dc = Int(nextRand() % 3) - 1
                    let nr = min(max(row + dr, 0), rows - 1)
                    let nc = min(max(col + dc, 0), cols - 1)
                    blockColors.swapAt(row * cols + col, nr * cols + nc)
                }
            }
            for i in 0..<blockColors.count {
                let jitter = Int(nextRand() % 29) - 14
                let c = blockColors[i]
                blockColors[i] = (
                    UInt8(min(max(Int(c.0) + jitter, 0), 255)),
                    UInt8(min(max(Int(c.1) + jitter, 0), 255)),
                    UInt8(min(max(Int(c.2) + jitter, 0), 255)),
                    c.3
                )
            }
        }

        for row in 0..<rows {
            for col in 0..<cols {
                let color = blockColors[row * cols + col]
                let startX = col * b
                let endX = min(w, startX + b)
                let startY = row * b
                let endY = min(h, startY + b)
                for y in startY..<endY {
                    for x in startX..<endX {
                        let idx = (y * w + x) * 4
                        pixels[idx] = color.0
                        pixels[idx + 1] = color.1
                        pixels[idx + 2] = color.2
                        pixels[idx + 3] = color.3
                    }
                }
            }
        }

        return ctx.makeImage()
    }

    public static func makeBlurredImage(from image: CGImage, radius: CGFloat, mode: BlurMode) -> CGImage? {
        let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var ci = CIImage(cgImage: image)

        if mode == .secure {
            // Downscale + high-radius blur + subtle film grain destroys recoverable text structure
            let downScale: CGFloat = 0.22
            let down = ci.transformed(by: CGAffineTransform(scaleX: downScale, y: downScale))
            let blurredSmall = down
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(radius * 0.45, 5)])
                .cropped(to: CGRect(x: 0, y: 0, width: max(1, extent.width * downScale), height: max(1, extent.height * downScale)))
            ci = blurredSmall
                .transformed(by: CGAffineTransform(scaleX: 1.0 / downScale, y: 1.0 / downScale))
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(radius * 0.65, 8)])
                .cropped(to: extent)
        } else {
            ci = ci
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
                .cropped(to: extent)
        }

        return RenderMemoryPool.sharedCIContext.createCGImage(ci, from: extent)
    }

    private static func drawSpotlights(_ spotlights: [AnnotationLayer], in ctx: CGContext, canvasSize: CGSize) {
        ctx.saveGState()
        let fullRect = CGRect(origin: .zero, size: canvasSize)
        let dimAlpha = CGFloat(min(max(spotlights.first?.opacity ?? 0.62, 0.15), 0.92))

        let path = CGMutablePath()
        path.addRect(fullRect)
        for spot in spotlights {
            let cgRect = CoordinateConverter.topLeftToBottomLeft(
                rect: spot.rect.standardized,
                canvasHeight: canvasSize.height
            )
            let radius = min(spot.cornerRadius, min(cgRect.width, cgRect.height) * 0.45)
            path.addRoundedRect(in: cgRect, cornerWidth: radius, cornerHeight: radius)
        }

        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: dimAlpha))
        ctx.fillPath(using: .evenOdd)

        // Subtle crisp outline on each spotlight window
        for spot in spotlights {
            let cgRect = CoordinateConverter.topLeftToBottomLeft(
                rect: spot.rect.standardized,
                canvasHeight: canvasSize.height
            )
            let radius = min(spot.cornerRadius, min(cgRect.width, cgRect.height) * 0.45)
            let border = CGPath(roundedRect: cgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(border)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawRectangle(_ layer: AnnotationLayer, filled: Bool, in ctx: CGContext, canvasHeight: CGFloat) {
        let cgRect = CoordinateConverter.topLeftToBottomLeft(rect: layer.rect.standardized, canvasHeight: canvasHeight)
        guard cgRect.width > 0.5 && cgRect.height > 0.5 else { return }

        ctx.saveGState()
        let radius = min(layer.cornerRadius, min(cgRect.width, cgRect.height) * 0.45)
        let path = CGPath(roundedRect: cgRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.setAlpha(CGFloat(layer.opacity))

        if filled {
            ctx.setFillColor(layer.color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(layer.color.cgColor)
            ctx.setLineWidth(max(1, layer.strokeWidth))
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawEllipse(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        let cgRect = CoordinateConverter.topLeftToBottomLeft(rect: layer.rect.standardized, canvasHeight: canvasHeight)
        guard cgRect.width > 0.5 && cgRect.height > 0.5 else { return }

        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))
        ctx.setStrokeColor(layer.color.cgColor)
        ctx.setLineWidth(max(1, layer.strokeWidth))
        ctx.strokeEllipse(in: cgRect)
        ctx.restoreGState()
    }

    private static func drawLine(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        let start = CoordinateConverter.topLeftToBottomLeft(point: layer.startPoint, canvasHeight: canvasHeight)
        let end = CoordinateConverter.topLeftToBottomLeft(point: layer.endPoint, canvasHeight: canvasHeight)

        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))
        ctx.setStrokeColor(layer.color.cgColor)
        ctx.setLineWidth(max(1, layer.strokeWidth))
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawArrow(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        let start = CoordinateConverter.topLeftToBottomLeft(point: layer.startPoint, canvasHeight: canvasHeight)
        let end = CoordinateConverter.topLeftToBottomLeft(point: layer.endPoint, canvasHeight: canvasHeight)
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 2 else { return }

        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))
        ctx.setStrokeColor(layer.color.cgColor)
        ctx.setFillColor(layer.color.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let width = max(2, layer.strokeWidth)
        let headLength = max(width * 3.8, 16)
        let headWidth = max(width * 2.8, 13)

        switch layer.arrowStyle {
        case .standard:
            let angle = atan2(end.y - start.y, end.x - start.x)
            let shaftEnd = CGPoint(
                x: end.x - cos(angle) * (headLength * 0.72),
                y: end.y - sin(angle) * (headLength * 0.72)
            )
            ctx.setLineWidth(width)
            ctx.move(to: start)
            ctx.addLine(to: shaftEnd)
            ctx.strokePath()
            drawFilledArrowHead(in: ctx, tip: end, angle: angle, length: headLength, width: headWidth)

        case .tapered:
            let angle = atan2(end.y - start.y, end.x - start.x)
            let perpX = -sin(angle)
            let perpY = cos(angle)
            let tailHalf = max(1.0, width * 0.25)
            let neckHalf = width * 0.85
            let neckCenter = CGPoint(
                x: end.x - cos(angle) * headLength,
                y: end.y - sin(angle) * headLength
            )

            let path = CGMutablePath()
            path.move(to: CGPoint(x: start.x + perpX * tailHalf, y: start.y + perpY * tailHalf))
            path.addLine(to: CGPoint(x: neckCenter.x + perpX * neckHalf, y: neckCenter.y + perpY * neckHalf))
            path.addLine(to: CGPoint(x: neckCenter.x + perpX * (headWidth * 0.6), y: neckCenter.y + perpY * (headWidth * 0.6)))
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: neckCenter.x - perpX * (headWidth * 0.6), y: neckCenter.y - perpY * (headWidth * 0.6)))
            path.addLine(to: CGPoint(x: neckCenter.x - perpX * neckHalf, y: neckCenter.y - perpY * neckHalf))
            path.addLine(to: CGPoint(x: start.x - perpX * tailHalf, y: start.y - perpY * tailHalf))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.fillPath()

        case .openChevron:
            let angle = atan2(end.y - start.y, end.x - start.x)
            ctx.setLineWidth(width)
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()

            let spread: CGFloat = .pi / 5.5
            let wing1 = CGPoint(x: end.x - cos(angle - spread) * headLength, y: end.y - sin(angle - spread) * headLength)
            let wing2 = CGPoint(x: end.x - cos(angle + spread) * headLength, y: end.y - sin(angle + spread) * headLength)
            ctx.move(to: wing1)
            ctx.addLine(to: end)
            ctx.addLine(to: wing2)
            ctx.strokePath()

        case .curved:
            let defaultMid = CGPoint(
                x: (start.x + end.x) * 0.5 - (end.y - start.y) * 0.25,
                y: (start.y + end.y) * 0.5 + (end.x - start.x) * 0.25
            )
            let cp = layer.controlPoint.map {
                CoordinateConverter.topLeftToBottomLeft(point: $0, canvasHeight: canvasHeight)
            } ?? defaultMid

            // Tangent at t = 1 of quadratic Bezier is (end - cp)
            let tangentAngle = atan2(end.y - cp.y, end.x - cp.x)
            let shaftEnd = CGPoint(
                x: end.x - cos(tangentAngle) * (headLength * 0.65),
                y: end.y - sin(tangentAngle) * (headLength * 0.65)
            )
            ctx.setLineWidth(width)
            ctx.move(to: start)
            ctx.addQuadCurve(to: shaftEnd, control: cp)
            ctx.strokePath()
            drawFilledArrowHead(in: ctx, tip: end, angle: tangentAngle, length: headLength, width: headWidth)
        }

        ctx.restoreGState()
    }

    private static func drawFilledArrowHead(
        in ctx: CGContext,
        tip: CGPoint,
        angle: CGFloat,
        length: CGFloat,
        width: CGFloat
    ) {
        let baseCenter = CGPoint(x: tip.x - cos(angle) * length, y: tip.y - sin(angle) * length)
        let perpX = -sin(angle)
        let perpY = cos(angle)
        let left = CGPoint(x: baseCenter.x + perpX * (width * 0.5), y: baseCenter.y + perpY * (width * 0.5))
        let right = CGPoint(x: baseCenter.x - perpX * (width * 0.5), y: baseCenter.y - perpY * (width * 0.5))
        let notch = CGPoint(x: tip.x - cos(angle) * (length * 0.78), y: tip.y - sin(angle) * (length * 0.78))

        let head = CGMutablePath()
        head.move(to: tip)
        head.addLine(to: left)
        head.addLine(to: notch)
        head.addLine(to: right)
        head.closeSubpath()
        ctx.addPath(head)
        ctx.fillPath()
    }

    private static func drawHighlighter(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        guard !layer.points.isEmpty else { return }
        let cgPoints = layer.points.map { CoordinateConverter.topLeftToBottomLeft(point: $0, canvasHeight: canvasHeight) }

        ctx.saveGState()
        ctx.setBlendMode(.multiply)
        ctx.setStrokeColor(layer.color.withAlpha(min(max(layer.opacity * 0.45, 0.2), 0.65)).cgColor)
        ctx.setLineWidth(max(12, layer.strokeWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if cgPoints.count == 1 {
            let p = cgPoints[0]
            ctx.move(to: p)
            ctx.addLine(to: CGPoint(x: p.x + 1, y: p.y))
        } else {
            ctx.move(to: cgPoints[0])
            for pt in cgPoints.dropFirst() {
                ctx.addLine(to: pt)
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawPencil(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        guard !layer.points.isEmpty else { return }
        let rawPoints = layer.points.map { CoordinateConverter.topLeftToBottomLeft(point: $0, canvasHeight: canvasHeight) }
        let pts = layer.smoothFreehand ? smoothPointsChaikin(rawPoints, iterations: 2) : rawPoints

        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))
        ctx.setStrokeColor(layer.color.cgColor)
        ctx.setLineWidth(max(1.5, layer.strokeWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if pts.count == 1 {
            let r = max(1.5, layer.strokeWidth) * 0.5
            ctx.setFillColor(layer.color.cgColor)
            ctx.fillEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: r * 2, height: r * 2))
        } else if pts.count == 2 {
            ctx.move(to: pts[0])
            ctx.addLine(to: pts[1])
            ctx.strokePath()
        } else {
            ctx.move(to: pts[0])
            for i in 1..<(pts.count - 1) {
                let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) * 0.5, y: (pts[i].y + pts[i + 1].y) * 0.5)
                ctx.addQuadCurve(to: mid, control: pts[i])
            }
            ctx.addLine(to: pts[pts.count - 1])
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Chaikin corner-cutting algorithm for silky smooth freehand pencil curves.
    public static func smoothPointsChaikin(_ points: [CGPoint], iterations: Int) -> [CGPoint] {
        guard points.count > 2, iterations > 0 else { return points }
        var current = points
        for _ in 0..<iterations {
            var next: [CGPoint] = [current[0]]
            for i in 0..<(current.count - 1) {
                let p0 = current[i]
                let p1 = current[i + 1]
                let q = CGPoint(x: 0.75 * p0.x + 0.25 * p1.x, y: 0.75 * p0.y + 0.25 * p1.y)
                let r = CGPoint(x: 0.25 * p0.x + 0.75 * p1.x, y: 0.25 * p0.y + 0.75 * p1.y)
                next.append(q)
                next.append(r)
            }
            next.append(current[current.count - 1])
            current = next
        }
        return current
    }

    private static func drawText(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        let text = layer.text.isEmpty ? "Text" : layer.text
        let font = NSFont(name: layer.fontName, size: max(10, layer.fontSize))
            ?? NSFont.systemFont(ofSize: max(10, layer.fontSize), weight: .semibold)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = .byWordWrapping

        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph
        ]

        let padX: CGFloat = 14
        let padY: CGFloat = 8

        switch layer.textStyle {
        case .plain:
            attributes[.foregroundColor] = layer.color.nsColor
        case .softShadow:
            attributes[.foregroundColor] = layer.color.nsColor
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.shadowBlurRadius = 6
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
            attributes[.shadow] = shadow
        case .filledPill:
            attributes[.foregroundColor] = layer.color.contrastingForeground.nsColor
        case .outlinedStroke:
            attributes[.foregroundColor] = layer.color.nsColor
            attributes[.strokeColor] = NSColor.white
            attributes[.strokeWidth] = -4.0
        case .glassBadge:
            attributes[.foregroundColor] = NSColor.white
        case .boldCallout:
            attributes[.foregroundColor] = layer.color.contrastingForeground.nsColor
        case .minimalUnderline:
            attributes[.foregroundColor] = layer.color.nsColor
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attributes[.underlineColor] = layer.color.nsColor
        }

        let attributed = NSAttributedString(string: text, attributes: attributes)
        let maxW = max(layer.rect.standardized.width, 80)
        let measured = attributed.boundingRect(
            with: CGSize(width: maxW, height: 2000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let boxW = max(measured.width + padX * 2, layer.rect.standardized.width)
        let boxH = max(measured.height + padY * 2, layer.rect.standardized.height)
        let topLeftBox = CGRect(x: layer.rect.standardized.minX, y: layer.rect.standardized.minY, width: boxW, height: boxH)
        let cgBox = CoordinateConverter.topLeftToBottomLeft(rect: topLeftBox, canvasHeight: canvasHeight)

        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))

        switch layer.textStyle {
        case .filledPill:
            let path = CGPath(roundedRect: cgBox, cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.22))
            ctx.setFillColor(layer.color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        case .glassBadge:
            let path = CGPath(roundedRect: cgBox, cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 0.76))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(layer.color.withAlpha(0.85).cgColor)
            ctx.setLineWidth(1.5)
            ctx.addPath(path)
            ctx.strokePath()
        case .boldCallout:
            let path = CGPath(roundedRect: cgBox, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.setFillColor(layer.color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
            ctx.setLineWidth(2.5)
            ctx.addPath(path)
            ctx.strokePath()
        case .plain, .softShadow, .outlinedStroke, .minimalUnderline:
            break
        }
        ctx.restoreGState()

        // Draw NSAttributedString in flipped NSGraphicsContext aligned to top-left
        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))
        ctx.translateBy(x: 0, y: canvasHeight)
        ctx.scaleBy(x: 1, y: -1)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let textDrawRect = CGRect(
            x: topLeftBox.minX + padX,
            y: topLeftBox.minY + padY,
            width: max(10, boxW - padX * 2),
            height: max(10, boxH - padY * 2)
        )
        attributed.draw(with: textDrawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private static func drawCounter(_ layer: AnnotationLayer, in ctx: CGContext, canvasHeight: CGFloat) {
        let box = layer.rect.standardized
        let diameter = max(min(box.width, box.height), 34)
        let centerTL = CGPoint(x: box.midX, y: box.midY)
        let centerCG = CoordinateConverter.topLeftToBottomLeft(point: centerTL, canvasHeight: canvasHeight)
        let circleRect = CGRect(
            x: centerCG.x - diameter * 0.5,
            y: centerCG.y - diameter * 0.5,
            width: diameter,
            height: diameter
        )

        ctx.saveGState()
        ctx.setAlpha(CGFloat(layer.opacity))

        // Optional pointer tail pointing toward endPoint
        if layer.counterHasPointer {
            let tipCG = CoordinateConverter.topLeftToBottomLeft(point: layer.endPoint, canvasHeight: canvasHeight)
            let dist = hypot(tipCG.x - centerCG.x, tipCG.y - centerCG.y)
            if dist > diameter * 0.55 {
                let angle = atan2(tipCG.y - centerCG.y, tipCG.x - centerCG.x)
                let perpX = -sin(angle)
                let perpY = cos(angle)
                let tailBaseHalf = diameter * 0.28
                let tail = CGMutablePath()
                tail.move(to: tipCG)
                tail.addLine(to: CGPoint(x: centerCG.x + perpX * tailBaseHalf, y: centerCG.y + perpY * tailBaseHalf))
                tail.addLine(to: CGPoint(x: centerCG.x - perpX * tailBaseHalf, y: centerCG.y - perpY * tailBaseHalf))
                tail.closeSubpath()
                ctx.setFillColor(layer.color.cgColor)
                ctx.addPath(tail)
                ctx.fillPath()
            }
        }

        // Badge circle with shadow & crisp white ring
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.3))
        ctx.setFillColor(layer.color.cgColor)
        ctx.fillEllipse(in: circleRect)
        ctx.restoreGState()

        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
        ctx.setLineWidth(max(2, diameter * 0.07))
        ctx.strokeEllipse(in: circleRect.insetBy(dx: 1, dy: 1))

        // Centered numeral
        let label = "\(layer.counterNumber)"
        let fontSize = diameter * (label.count > 1 ? 0.44 : 0.54)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: layer.color.contrastingForeground.nsColor
        ]
        let attrStr = NSAttributedString(string: label, attributes: attrs)
        let textSize = attrStr.size()

        ctx.translateBy(x: 0, y: canvasHeight)
        ctx.scaleBy(x: 1, y: -1)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let drawPoint = CGPoint(
            x: centerTL.x - textSize.width * 0.5,
            y: centerTL.y - textSize.height * 0.5
        )
        attrStr.draw(at: drawPoint)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}

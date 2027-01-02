import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO

public struct AutoBalanceResult: Equatable, Sendable {
    public let edgeColor: CodableColor
    public let topExtraPadding: CGFloat
    public let bottomExtraPadding: CGFloat
    public let leftExtraPadding: CGFloat
    public let rightExtraPadding: CGFloat
    public let recommendedInset: CGFloat
}

public enum BackgroundRenderer {
    /// Analyzes the border pixels of `image` to find the dominant edge color (for inset matching)
    /// and measures asymmetric margin distribution for smart asymmetric margin auto-balancing.
    public static func analyzeAutoBalance(for image: CGImage) -> AutoBalanceResult {
        let sampleW = min(image.width, 96)
        let sampleH = min(image.height, 96)
        guard sampleW > 4, sampleH > 4 else {
            return AutoBalanceResult(
                edgeColor: .white,
                topExtraPadding: 0,
                bottomExtraPadding: 0,
                leftExtraPadding: 0,
                rightExtraPadding: 0,
                recommendedInset: 10
            )
        }

        let bytesPerRow = sampleW * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * sampleH)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return AutoBalanceResult(
                edgeColor: .white,
                topExtraPadding: 0,
                bottomExtraPadding: 0,
                leftExtraPadding: 0,
                rightExtraPadding: 0,
                recommendedInset: 10
            )
        }

        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        func pixelRGBA(x: Int, y: Int) -> (Double, Double, Double, Double) {
            let idx = (y * sampleW + x) * 4
            return (
                Double(pixels[idx]) / 255.0,
                Double(pixels[idx + 1]) / 255.0,
                Double(pixels[idx + 2]) / 255.0,
                Double(pixels[idx + 3]) / 255.0
            )
        }

        // Sample perimeter pixels to determine dominant border color
        var rSum = 0.0, gSum = 0.0, bSum = 0.0, count = 0.0
        for x in 0..<sampleW {
            for y in [0, 1, sampleH - 2, sampleH - 1] {
                let p = pixelRGBA(x: x, y: y)
                if p.3 > 0.4 {
                    rSum += p.0; gSum += p.1; bSum += p.2; count += 1
                }
            }
        }
        for y in 2..<(sampleH - 2) {
            for x in [0, 1, sampleW - 2, sampleW - 1] {
                let p = pixelRGBA(x: x, y: y)
                if p.3 > 0.4 {
                    rSum += p.0; gSum += p.1; bSum += p.2; count += 1
                }
            }
        }

        let edgeColor: CodableColor
        if count > 0 {
            edgeColor = CodableColor(red: rSum / count, green: gSum / count, blue: bSum / count, alpha: 1.0)
        } else {
            edgeColor = .white
        }

        // Find bounding box of pixels that visually differ from edgeColor
        var minX = sampleW, maxX = 0, minY = sampleH, maxY = 0
        let threshold = 0.08
        for y in 0..<sampleH {
            for x in 0..<sampleW {
                let p = pixelRGBA(x: x, y: y)
                let dist = abs(p.0 - edgeColor.red) + abs(p.1 - edgeColor.green) + abs(p.2 - edgeColor.blue)
                if dist > threshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        if minX >= maxX || minY >= maxY {
            return AutoBalanceResult(
                edgeColor: edgeColor,
                topExtraPadding: 0,
                bottomExtraPadding: 0,
                leftExtraPadding: 0,
                rightExtraPadding: 0,
                recommendedInset: 10
            )
        }

        let leftMargin = Double(minX) / Double(sampleW)
        let rightMargin = Double(sampleW - 1 - maxX) / Double(sampleW)
        let topMargin = Double(minY) / Double(sampleH)
        let bottomMargin = Double(sampleH - 1 - maxY) / Double(sampleH)

        let scaleX = CGFloat(image.width) * 0.08
        let scaleY = CGFloat(image.height) * 0.08

        let leftExtra = max(0, CGFloat(rightMargin - leftMargin) * scaleX)
        let rightExtra = max(0, CGFloat(leftMargin - rightMargin) * scaleX)
        let topExtra = max(0, CGFloat(bottomMargin - topMargin) * scaleY)
        let bottomExtra = max(0, CGFloat(topMargin - bottomMargin) * scaleY)

        return AutoBalanceResult(
            edgeColor: edgeColor,
            topExtraPadding: min(topExtra, 40),
            bottomExtraPadding: min(bottomExtra, 40),
            leftExtraPadding: min(leftExtra, 40),
            rightExtraPadding: min(rightExtra, 40),
            recommendedInset: max(6, min(CGFloat(min(image.width, image.height)) * 0.02, 20))
        )
    }

    /// Renders a standalone background swatch/canvas of `size` for previews, thumbnails, or final export.
    public static func renderBackgroundOnly(
        configuration: BackgroundConfiguration,
        size: CGSize
    ) -> CGImage? {
        let width = max(1, Int(round(size.width)))
        let height = max(1, Int(round(size.height)))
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

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        drawBackground(in: ctx, rect: rect, configuration: configuration)
        return ctx.makeImage()
    }

    /// Draws the configured background (gradient, procedural wallpaper, blurred wallpaper, solid color, or custom image)
    /// into a CoreGraphics context in `rect`.
    public static func drawBackground(
        in ctx: CGContext,
        rect: CGRect,
        configuration: BackgroundConfiguration
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch configuration.kind {
        case .none:
            ctx.clear(rect)
        case .solid:
            ctx.setFillColor(configuration.solidColor.cgColor)
            ctx.fill(rect)
        case .gradient:
            let def = BackgroundCatalog.gradient(for: configuration.gradientID)
            drawGradient(in: ctx, rect: rect, definition: def)
        case .wallpaper:
            let def = BackgroundCatalog.wallpaper(for: configuration.wallpaperID)
            drawProceduralWallpaper(in: ctx, rect: rect, definition: def, blurRadius: 0)
        case .blurred:
            let def = BackgroundCatalog.wallpaper(for: configuration.wallpaperID)
            drawProceduralWallpaper(in: ctx, rect: rect, definition: def, blurRadius: max(rect.width, rect.height) * 0.045)
        case .customImage:
            if let path = configuration.customImagePath,
               let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) {
                drawAspectFill(cg, in: ctx, rect: rect)
            } else {
                let def = BackgroundCatalog.gradient(for: configuration.gradientID)
                drawGradient(in: ctx, rect: rect, definition: def)
            }
        }
    }

    /// Composites `foreground` over the configured background with padding, inset, auto-balancing,
    /// rounded corners, drop shadow, aspect ratio, and 3x3 alignment.
    public static func composite(
        foreground: CGImage,
        configuration: BackgroundConfiguration
    ) -> CGImage? {
        autoreleasepool {
            compositeImpl(foreground: foreground, configuration: configuration)
        }
    }

    private static func compositeImpl(
        foreground: CGImage,
        configuration: BackgroundConfiguration
    ) -> CGImage? {
        guard configuration.enabled, configuration.kind != .none else {
            return foreground
        }

        let fgW = CGFloat(foreground.width)
        let fgH = CGFloat(foreground.height)
        let auto = configuration.autoBalance ? analyzeAutoBalance(for: foreground) : nil

        let inset = configuration.inset
        let innerCardW = fgW + inset * 2 + (auto?.leftExtraPadding ?? 0) + (auto?.rightExtraPadding ?? 0)
        let innerCardH = fgH + inset * 2 + (auto?.topExtraPadding ?? 0) + (auto?.bottomExtraPadding ?? 0)

        let pad = max(0, configuration.padding)
        var canvasW = innerCardW + pad * 2
        var canvasH = innerCardH + pad * 2

        if let targetRatio = configuration.aspectRatio.ratio {
            let currentRatio = canvasW / max(canvasH, 1)
            if currentRatio < targetRatio {
                canvasW = canvasH * targetRatio
            } else {
                canvasH = canvasW / targetRatio
            }
        }

        let outW = max(1, Int(round(canvasW)))
        let outH = max(1, Int(round(canvasH)))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)
        drawBackground(in: ctx, rect: canvasRect, configuration: configuration)

        // Compute card position inside padded safe area according to 3x3 alignment
        let availW = max(0, CGFloat(outW) - pad * 2 - innerCardW)
        let availH = max(0, CGFloat(outH) - pad * 2 - innerCardH)
        let cardX = pad + availW * configuration.alignment.horizontalFactor
        // Note: CGContext Y=0 is bottom, so invert verticalFactor (0 = top, 1 = bottom)
        let cardY = pad + availH * (1.0 - configuration.alignment.verticalFactor)
        let cardRect = CGRect(x: cardX, y: cardY, width: innerCardW, height: innerCardH)

        let corner = min(configuration.cornerRadius, min(innerCardW, innerCardH) * 0.45)
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        // Realistic two-layer ambient + directional drop shadow
        if configuration.shadowIntensity > 0.01 {
            let intensity = min(max(configuration.shadowIntensity, 0), 1)
            ctx.saveGState()
            let blur1 = CGFloat(18 + intensity * 58)
            let offset1 = CGSize(width: 0, height: -CGFloat(8 + intensity * 24))
            ctx.setShadow(
                offset: offset1,
                blur: blur1,
                color: CGColor(red: 0, green: 0, blue: 0, alpha: CGFloat(0.18 + intensity * 0.42))
            )
            ctx.addPath(cardPath)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()

            // Crisp contact shadow
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -2),
                blur: CGFloat(6 + intensity * 12),
                color: CGColor(red: 0, green: 0, blue: 0, alpha: CGFloat(0.14 + intensity * 0.22))
            )
            ctx.addPath(cardPath)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // Clip to rounded card and paint inset backdrop + foreground image
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()

        let insetFill = configuration.insetColor ?? auto?.edgeColor ?? .white
        if inset > 0 || (auto != nil) {
            ctx.setFillColor(insetFill.cgColor)
            ctx.fill(cardRect)
        }

        let fgRect = CGRect(
            x: cardRect.minX + inset + (auto?.leftExtraPadding ?? 0),
            y: cardRect.minY + inset + (auto?.bottomExtraPadding ?? 0),
            width: fgW,
            height: fgH
        )
        ctx.draw(foreground, in: fgRect)
        ctx.restoreGState()

        // Subtle crisp 1px specular border for studio polish
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()

        return ctx.makeImage()
    }

    // MARK: - Gradient & Wallpaper Helpers

    private static func drawGradient(in ctx: CGContext, rect: CGRect, definition: GradientDefinition) {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let cgColors = definition.colors.map(\.cgColor) as CFArray
        let count = max(definition.colors.count, 2)
        var locations: [CGFloat] = []
        for i in 0..<count {
            locations.append(CGFloat(i) / CGFloat(count - 1))
        }

        if let gradient = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: &locations) {
            let radians = definition.angleDegrees * .pi / 180.0
            let dx = cos(radians)
            let dy = sin(radians)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let halfDiag = hypot(rect.width, rect.height) * 0.5
            let start = CGPoint(x: center.x - dx * halfDiag, y: center.y - dy * halfDiag)
            let end = CGPoint(x: center.x + dx * halfDiag, y: center.y + dy * halfDiag)
            ctx.drawLinearGradient(
                gradient,
                start: start,
                end: end,
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Layered soft radial mesh accent glow for authentic ChengYing depth
        if let glow = definition.accentGlow {
            let glowColors = [glow.withAlpha(0.42).cgColor, glow.withAlpha(0.0).cgColor] as CFArray
            let glowLocs: [CGFloat] = [0.0, 1.0]
            if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: glowLocs) {
                let glowCenter = CGPoint(x: rect.minX + rect.width * 0.78, y: rect.minY + rect.height * 0.76)
                let radius = max(rect.width, rect.height) * 0.72
                ctx.drawRadialGradient(
                    radial,
                    startCenter: glowCenter,
                    startRadius: 0,
                    endCenter: glowCenter,
                    endRadius: radius,
                    options: [.drawsAfterEndLocation]
                )
            }
        }
    }

    private static func drawProceduralWallpaper(
        in ctx: CGContext,
        rect: CGRect,
        definition: WallpaperDefinition,
        blurRadius: CGFloat
    ) {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        // Render wallpaper to offscreen buffer if blur is requested
        let targetCtx: CGContext
        let offscreenCtx: CGContext?
        if blurRadius > 0.5 {
            offscreenCtx = CGContext(
                data: nil,
                width: max(1, Int(rect.width)),
                height: max(1, Int(rect.height)),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            targetCtx = offscreenCtx ?? ctx
        } else {
            offscreenCtx = nil
            targetCtx = ctx
        }

        let drawRect = offscreenCtx != nil ? CGRect(origin: .zero, size: rect.size) : rect

        // 1. Base multi-stop gradient
        let baseGrad = GradientDefinition(
            id: definition.id,
            name: definition.name,
            colors: definition.baseColors,
            angleDegrees: 120,
            accentGlow: definition.ribbonColors.first
        )
        drawGradient(in: targetCtx, rect: drawRect, definition: baseGrad)

        // 2. Sculpted organic macOS-inspired luminous waves
        targetCtx.saveGState()
        for (idx, ribbonColor) in definition.ribbonColors.enumerated() {
            let phase = CGFloat(idx) * 0.24
            let wavePath = CGMutablePath()
            let baseY = drawRect.minY + drawRect.height * (0.22 + phase)
            wavePath.move(to: CGPoint(x: drawRect.minX - 20, y: drawRect.minY - 20))
            wavePath.addLine(to: CGPoint(x: drawRect.minX - 20, y: baseY))
            wavePath.addCurve(
                to: CGPoint(x: drawRect.maxX + 20, y: baseY + drawRect.height * (0.18 - phase * 0.3)),
                control1: CGPoint(x: drawRect.minX + drawRect.width * 0.32, y: baseY + drawRect.height * 0.36),
                control2: CGPoint(x: drawRect.minX + drawRect.width * 0.68, y: baseY - drawRect.height * 0.22)
            )
            wavePath.addLine(to: CGPoint(x: drawRect.maxX + 20, y: drawRect.minY - 20))
            wavePath.closeSubpath()

            targetCtx.saveGState()
            targetCtx.addPath(wavePath)
            targetCtx.clip()

            let colors = [
                ribbonColor.withAlpha(0.55).cgColor,
                ribbonColor.withAlpha(0.08).cgColor
            ] as CFArray
            let locs: [CGFloat] = [0.0, 1.0]
            if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locs) {
                targetCtx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: drawRect.minX, y: baseY + drawRect.height * 0.35),
                    end: CGPoint(x: drawRect.maxX, y: drawRect.minY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            targetCtx.restoreGState()
        }
        targetCtx.restoreGState()

        if let offscreenCtx, let raw = offscreenCtx.makeImage() {
            let ci = CIImage(cgImage: raw)
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
                .cropped(to: CGRect(origin: .zero, size: rect.size))
            if let blurred = RenderMemoryPool.sharedCIContext.createCGImage(ci, from: CGRect(origin: .zero, size: rect.size)) {
                ctx.draw(blurred, in: rect)
                return
            }
            ctx.draw(raw, in: rect)
        }
    }

    private static func drawAspectFill(_ image: CGImage, in ctx: CGContext, rect: CGRect) {
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        guard imgW > 0, imgH > 0 else { return }

        let scale = max(rect.width / imgW, rect.height / imgH)
        let drawW = imgW * scale
        let drawH = imgH * scale
        let drawRect = CGRect(
            x: rect.midX - drawW * 0.5,
            y: rect.midY - drawH * 0.5,
            width: drawW,
            height: drawH
        )
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.draw(image, in: drawRect)
        ctx.restoreGState()
    }
}

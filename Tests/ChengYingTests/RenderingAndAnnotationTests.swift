import CoreGraphics
import Foundation
import Testing
@testable import ChengYingCore

@Suite("AnnotationRenderer & All 12 Annotation Tools")
struct RenderingAndAnnotationTests {
    private func makeCheckerboardImage(width: Int = 400, height: Int = 300) -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Crisp black-and-blue vertical stripes inside redaction test region
        for x in stride(from: 40, to: 180, by: 8) {
            ctx.setFillColor(x % 16 == 0 ? CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1) : CGColor(red: 0.15, green: 0.4, blue: 0.9, alpha: 1))
            ctx.fill(CGRect(x: x, y: 80, width: 4, height: 140))
        }
        return ctx.makeImage()!
    }

    private func averageLuma(in image: CGImage, topLeftRect: CGRect) -> Double {
        let cropped = image.cropping(to: topLeftRect.integral)!
        let w = cropped.width, h = cropped.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0
        for i in stride(from: 0, to: buf.count, by: 4) {
            sum += 0.299 * Double(buf[i]) + 0.587 * Double(buf[i + 1]) + 0.114 * Double(buf[i + 2])
        }
        return sum / Double(w * h)
    }

    private func pixelDiffRatio(_ a: CGImage, _ b: CGImage, region: CGRect) -> Double {
        let ca = a.cropping(to: region.integral)!
        let cb = b.cropping(to: region.integral)!
        let w = min(ca.width, cb.width), h = min(ca.height, cb.height)
        var ba = [UInt8](repeating: 0, count: w * h * 4)
        var bb = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctxA = CGContext(data: &ba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let ctxB = CGContext(data: &bb, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctxA.draw(ca, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctxB.draw(cb, in: CGRect(x: 0, y: 0, width: w, height: h))
        var changed = 0
        for i in stride(from: 0, to: ba.count, by: 4) {
            let diff = abs(Int(ba[i]) - Int(bb[i])) + abs(Int(ba[i + 1]) - Int(bb[i + 1])) + abs(Int(ba[i + 2]) - Int(bb[i + 2]))
            if diff > 15 { changed += 1 }
        }
        return Double(changed) / Double(w * h)
    }

    @Test("All 12 annotation tools, 4 arrow styles, and 7 text styles render cleanly")
    func renderAllTools() {
        let base = makeCheckerboardImage(width: 640, height: 480)
        var layers: [AnnotationLayer] = [
            AnnotationLayer(kind: .rectangle, rect: CGRect(x: 20, y: 20, width: 100, height: 60), color: .red, strokeWidth: 4),
            AnnotationLayer(kind: .filledRectangle, rect: CGRect(x: 140, y: 20, width: 80, height: 50), color: .accentBlue),
            AnnotationLayer(kind: .ellipse, rect: CGRect(x: 240, y: 20, width: 90, height: 60), color: .green, strokeWidth: 4),
            AnnotationLayer(kind: .line, startPoint: CGPoint(x: 20, y: 110), endPoint: CGPoint(x: 160, y: 130), color: .orange, strokeWidth: 4),
            AnnotationLayer(kind: .pixelate, rect: CGRect(x: 40, y: 160, width: 120, height: 70), redactionIntensity: 0.7, randomizePixelate: true, randomSeed: 99),
            AnnotationLayer(kind: .blur, rect: CGRect(x: 180, y: 160, width: 120, height: 70), blurMode: .secure, redactionIntensity: 0.8),
            AnnotationLayer(kind: .counter, rect: CGRect(x: 340, y: 160, width: 42, height: 42), endPoint: CGPoint(x: 395, y: 210), color: .accentBlue, counterNumber: 1, counterHasPointer: true),
            AnnotationLayer(kind: .highlighter, points: [CGPoint(x: 40, y: 280), CGPoint(x: 260, y: 280)], color: .yellow, strokeWidth: 22),
            AnnotationLayer(kind: .pencil, points: [CGPoint(x: 40, y: 340), CGPoint(x: 100, y: 310), CGPoint(x: 180, y: 360), CGPoint(x: 260, y: 320)], color: .purple, strokeWidth: 5, smoothFreehand: true)
        ]

        // All 4 arrow styles
        for (i, style) in ArrowStyle.allCases.enumerated() {
            let y = CGFloat(250 + i * 45)
            layers.append(AnnotationLayer(
                kind: .arrow,
                startPoint: CGPoint(x: 320, y: y),
                endPoint: CGPoint(x: 470, y: y + 18),
                controlPoint: style == .curved ? CGPoint(x: 395, y: y - 35) : nil,
                color: .red,
                strokeWidth: 5,
                arrowStyle: style
            ))
        }

        // All 7 text styles
        for (i, style) in TextAnnotationStyle.allCases.enumerated() {
            layers.append(AnnotationLayer(
                kind: .text,
                rect: CGRect(x: 485, y: CGFloat(20 + i * 60), width: 140, height: 40),
                color: .accentBlue,
                text: style.displayName,
                fontSize: 18,
                textStyle: style
            ))
        }

        let rendered = AnnotationRenderer.render(baseImage: base, layers: layers)
        #expect(rendered != nil)
        #expect(rendered?.width == 640)
        #expect(rendered?.height == 480)
        if let rendered {
            let changed = pixelDiffRatio(base, rendered, region: CGRect(x: 0, y: 0, width: 640, height: 480))
            #expect(changed > 0.08)
        }
    }

    @Test("Spotlight dims outside area while preserving brightness inside spotlight")
    func spotlightDimming() {
        let base = makeCheckerboardImage(width: 400, height: 300)
        let spotRect = CGRect(x: 200, y: 100, width: 150, height: 100)
        let spot = AnnotationLayer(kind: .spotlight, rect: spotRect, cornerRadius: 10, opacity: 0.7)
        let rendered = AnnotationRenderer.render(baseImage: base, layers: [spot])!

        let outsideBefore = averageLuma(in: base, topLeftRect: CGRect(x: 5, y: 5, width: 30, height: 30))
        let outsideAfter = averageLuma(in: rendered, topLeftRect: CGRect(x: 5, y: 5, width: 30, height: 30))
        let insideBefore = averageLuma(in: base, topLeftRect: CGRect(x: 230, y: 120, width: 60, height: 60))
        let insideAfter = averageLuma(in: rendered, topLeftRect: CGRect(x: 230, y: 120, width: 60, height: 60))

        #expect(outsideAfter < outsideBefore * 0.5)
        #expect(abs(insideAfter - insideBefore) < 3.0)
    }

    @Test("Pixelate randomization alters blocks compared to non-randomized pixelation")
    func pixelateRandomization() {
        let base = makeCheckerboardImage(width: 400, height: 300)
        let region = CGRect(x: 40, y: 80, width: 140, height: 140)
        let plain = AnnotationRenderer.render(
            baseImage: base,
            layers: [AnnotationLayer(kind: .pixelate, rect: region, redactionIntensity: 0.5, randomizePixelate: false)]
        )!
        let randomized = AnnotationRenderer.render(
            baseImage: base,
            layers: [AnnotationLayer(kind: .pixelate, rect: region, redactionIntensity: 0.5, randomizePixelate: true, randomSeed: 12345)]
        )!

        let diff = pixelDiffRatio(plain, randomized, region: region)
        #expect(diff > 0.25)
    }

    @Test("Crop, rotate 90 deg, and resize transform pipeline")
    func cropRotateResize() {
        let base = makeCheckerboardImage(width: 400, height: 300)
        let cropped = AnnotationRenderer.render(
            baseImage: base,
            cropRect: CGRect(x: 50, y: 50, width: 200, height: 100),
            transform: ImageTransform(rotation90Steps: 1)
        )!
        // 200x100 rotated 90 deg becomes 100x200
        #expect(cropped.width == 100)
        #expect(cropped.height == 200)
    }
}

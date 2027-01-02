import CoreGraphics
import Foundation
import Testing
@testable import ChengYingCore

@Suite("ScrollingStitcher (Vertical & Horizontal)")
struct ScrollingStitcherTests {
    /// Generates a rich multi-pattern tall vertical canvas where every horizontal band has unique visual features.
    private func makeTallDocument(width: Int = 300, totalHeight: Int = 900) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: totalHeight, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.98, green: 0.98, blue: 0.99, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalHeight))

        // Unique non-repeating bars & blocks along vertical axis
        for row in 0..<(totalHeight / 30) {
            let y = CGFloat(row * 30)
            let hueR = CGFloat((row * 47) % 210 + 30) / 255.0
            let hueG = CGFloat((row * 83) % 210 + 30) / 255.0
            let hueB = CGFloat((row * 131) % 210 + 30) / 255.0
            let barX = CGFloat(25 + (row * 29) % 140)
            let barW = CGFloat(60 + (row * 17) % 70)
            ctx.setFillColor(CGColor(red: hueR, green: hueG, blue: hueB, alpha: 1))
            ctx.fill(CGRect(x: barX, y: y + 4, width: barW, height: 18))
            ctx.setFillColor(CGColor(red: 0.15, green: 0.18, blue: 0.25, alpha: 1))
            ctx.fill(CGRect(x: 10, y: y + 8, width: CGFloat(12 + (row % 5) * 6), height: 10))
        }
        return ctx.makeImage()!
    }

    private func makeWideDocument(totalWidth: Int = 900, height: Int = 260) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: totalWidth, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: totalWidth, height: height))

        for col in 0..<(totalWidth / 30) {
            let x = CGFloat(col * 30)
            let hueR = CGFloat((col * 53) % 210 + 30) / 255.0
            let hueG = CGFloat((col * 97) % 210 + 30) / 255.0
            let hueB = CGFloat((col * 149) % 210 + 30) / 255.0
            let barY = CGFloat(25 + (col * 23) % 130)
            let barH = CGFloat(50 + (col * 19) % 65)
            ctx.setFillColor(CGColor(red: hueR, green: hueG, blue: hueB, alpha: 1))
            ctx.fill(CGRect(x: x + 4, y: barY, width: 18, height: barH))
        }
        return ctx.makeImage()!
    }

    private func overlayStickyHeader(on frame: CGImage, headerHeight: Int = 36) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        // Top of image in CGContext is y = height - headerHeight
        ctx.setFillColor(CGColor(red: 0.12, green: 0.15, blue: 0.22, alpha: 1))
        ctx.fill(CGRect(x: 0, y: frame.height - headerHeight, width: frame.width, height: headerHeight))
        return ctx.makeImage()!
    }

    @Test("Vertical scrolling stitcher reconstructs full height accurately even with sticky header and duplicate frames")
    func verticalScrollingWithStickyHeader() {
        let doc = makeTallDocument(width: 300, totalHeight: 840)
        let viewportH = 300
        let scrollOffsets = [0, 120, 120, 260, 400, 540, 540] // includes stationary duplicates!

        let stitcher = ScrollingStitcher(direction: .vertical)
        for y in scrollOffsets {
            let raw = doc.cropping(to: CGRect(x: 0, y: y, width: 300, height: viewportH))!
            let withSticky = overlayStickyHeader(on: raw, headerHeight: 36)
            stitcher.append(frame: withSticky)
        }

        let stitched = stitcher.makeStitchedImage()
        #expect(stitched != nil)
        #expect(stitched?.width == 300)
        // Exact expected total height is 840 (allow +-4px tolerance)
        #expect(abs((stitched?.height ?? 0) - 840) <= 4)
        #expect(stitcher.consecutiveStationaryFrames >= 1)
    }

    @Test("Horizontal scrolling stitcher reconstructs full width accurately")
    func horizontalScrolling() {
        let doc = makeWideDocument(totalWidth: 820, height: 260)
        let viewportW = 300
        let scrollOffsets = [0, 130, 260, 390, 520]

        let stitcher = ScrollingStitcher(direction: .horizontal)
        for x in scrollOffsets {
            let frame = doc.cropping(to: CGRect(x: x, y: 0, width: viewportW, height: 260))!
            stitcher.append(frame: frame)
        }

        let stitched = stitcher.makeStitchedImage()
        #expect(stitched != nil)
        #expect(stitched?.height == 260)
        #expect(abs((stitched?.width ?? 0) - 820) <= 4)
    }
}

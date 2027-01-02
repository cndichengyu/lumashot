import CoreGraphics
import Foundation
import Testing
@testable import ChengYingCore

@Suite("Memory Hygiene & Anti-Bloat Guarantees")
struct MemoryHygieneTests {
    private func makeImage(width: Int, height: Int, seed: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for r in 0..<(height / 24) {
            let y = CGFloat(r * 24)
            let v = CGFloat(((r + seed) * 59) % 200 + 30) / 255.0
            ctx.setFillColor(CGColor(red: v, green: 1.0 - v * 0.5, blue: 0.4, alpha: 1))
            ctx.fill(CGRect(x: CGFloat(15 + (r * 31) % max(1, width - 80)), y: y + 4, width: 52, height: 14))
        }
        return ctx.makeImage()!
    }

    @Test("BoundedThumbnailCache downsamples, caches, and clears completely on purge")
    func thumbnailCacheBoundsAndPurge() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("chengying-thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pngURL = tempDir.appendingPathComponent("big.png")
        let big = makeImage(width: 1200, height: 800, seed: 7)
        try ImageExporter.write(image: big, to: pngURL, format: .png)

        let cache = BoundedThumbnailCache(countLimit: 2, totalCostLimitBytes: 2 * 1024 * 1024)
        let thumb = cache.thumbnail(forPath: pngURL.path, maxPixelSize: 200)
        #expect(thumb != nil)
        #expect((thumb?.size.width ?? 0) <= 200)
        #expect(cache.contains(path: pngURL.path, maxPixelSize: 200))

        cache.purge()
        #expect(!cache.contains(path: pngURL.path, maxPixelSize: 200))
    }

    @Test("ScrollingStitcher retains only delta strips (not full duplicate frames) and frees everything on reset")
    func scrollingStitcherDeltaStripMemory() {
        let tall = makeImage(width: 240, height: 760, seed: 3)
        let stitcher = ScrollingStitcher(direction: .vertical)
        for y in [0, 80, 160, 240, 320, 400, 460] {
            let viewport = tall.cropping(to: CGRect(x: 0, y: y, width: 240, height: 300))!
            stitcher.append(frame: viewport)
        }

        // 7 full frames would be 7 * 300 = 2100 px height; delta-strip storage equals stitched height (~760 px)!
        #expect(stitcher.totalStoredStripPixels <= 780)
        #expect(stitcher.totalStoredStripPixels < 7 * 300 / 2)

        stitcher.reset()
        #expect(stitcher.frameCount == 0)
        #expect(stitcher.totalStoredStripPixels == 0)
        #expect(stitcher.makeStitchedImage() == nil)
    }

    @Test("OCRResult JSON Codable round-trip and Mach MemoryDiagnostics / RenderMemoryPool purge")
    func ocrCodableAndDiagnostics() throws {
        let sample = OCRResult(
            lines: [OCRTextLine(text: "Zero Bloat", confidence: 0.99, pixelRect: CGRect(x: 10, y: 20, width: 120, height: 30))],
            qrPayloads: ["https://github.com/cndichengyu/chengying"]
        )
        let encoded = try JSONEncoder().encode(sample)
        let decoded = try JSONDecoder().decode(OCRResult.self, from: encoded)
        #expect(decoded == sample)

        RenderMemoryPool.purgeCaches()
        let mb = MemoryDiagnostics.currentFootprintMB()
        #expect(mb > 0.5 && mb < 4096.0)
    }
}

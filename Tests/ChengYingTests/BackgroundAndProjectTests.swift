import CoreGraphics
import Foundation
import Testing
@testable import ChengYingCore

@Suite("BackgroundRenderer & .chengying Project Persistence")
struct BackgroundAndProjectTests {
    private func makeTestScreenshot(width: Int = 320, height: Int = 200) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Light cream background with content pushed to left side (tests auto-balancing)
        ctx.setFillColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0))
        ctx.fill(CGRect(x: 16, y: 40, width: 120, height: 120))
        return ctx.makeImage()!
    }

    @Test("All 20 gradients, 6 wallpapers, 3 blurred variants, and 18 plain colors render cleanly")
    func catalogCompletenessAndRendering() {
        #expect(BackgroundCatalog.gradients.count == 20)
        #expect(BackgroundCatalog.wallpapers.count == 6)
        #expect(BackgroundCatalog.blurredWallpapers.count == 3)
        #expect(CodableColor.backgroundPlainPalette.count == 18)

        for grad in BackgroundCatalog.gradients {
            let cfg = BackgroundConfiguration(enabled: true, kind: .gradient, gradientID: grad.id)
            let img = BackgroundRenderer.renderBackgroundOnly(configuration: cfg, size: CGSize(width: 120, height: 80))
            #expect(img != nil)
            #expect(img?.width == 120)
            #expect(img?.height == 80)
        }

        for wp in BackgroundCatalog.wallpapers {
            let cfg = BackgroundConfiguration(enabled: true, kind: .wallpaper, wallpaperID: wp.id)
            let img = BackgroundRenderer.renderBackgroundOnly(configuration: cfg, size: CGSize(width: 160, height: 100))
            #expect(img != nil)
        }

        for bwp in BackgroundCatalog.blurredWallpapers {
            let cfg = BackgroundConfiguration(enabled: true, kind: .blurred, wallpaperID: bwp.id)
            let img = BackgroundRenderer.renderBackgroundOnly(configuration: cfg, size: CGSize(width: 160, height: 100))
            #expect(img != nil)
        }
    }

    @Test("Smart margin balancing detects edge color and balances asymmetric screenshot")
    func autoBalanceAndAspectRatio() {
        let fg = makeTestScreenshot(width: 320, height: 200)
        let balance = BackgroundRenderer.analyzeAutoBalance(for: fg)
        // Edge color should be near the light cream border (~0.96, 0.97, 0.99)
        #expect(balance.edgeColor.red > 0.88)
        #expect(balance.edgeColor.blue > 0.90)
        // Content is near left edge, so leftExtraPadding should exceed rightExtraPadding
        #expect(balance.leftExtraPadding > balance.rightExtraPadding)

        let cfg = BackgroundConfiguration(
            enabled: true,
            kind: .gradient,
            gradientID: "g01",
            padding: 60,
            inset: 12,
            autoBalance: true,
            shadowIntensity: 0.5,
            cornerRadius: 16,
            aspectRatio: .ratio16x9,
            alignment: .center
        )
        let composited = BackgroundRenderer.composite(foreground: fg, configuration: cfg)!
        let ratio = Double(composited.width) / Double(composited.height)
        #expect(abs(ratio - (16.0 / 9.0)) < 0.03)
    }

    @Test("Editable .chengying project file round-trip save and load")
    func projectFileRoundTrip() throws {
        let fg = makeTestScreenshot(width: 240, height: 160)
        let pngData = ImageExporter.pngData(from: fg)!
        let project = ChengYingProject(
            title: "Design Review",
            baseImagePNGData: pngData,
            cropRect: CGRect(x: 10, y: 10, width: 200, height: 140),
            transform: ImageTransform(rotation90Steps: 0, flipHorizontal: true),
            background: BackgroundConfiguration(enabled: true, kind: .gradient, gradientID: "g04", padding: 50),
            layers: [
                AnnotationLayer(kind: .arrow, startPoint: CGPoint(x: 20, y: 20), endPoint: CGPoint(x: 140, y: 90), color: .red, arrowStyle: .curved),
                AnnotationLayer(kind: .counter, rect: CGRect(x: 140, y: 80, width: 38, height: 38), color: .accentBlue, counterNumber: 2)
            ]
        )

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).\(ChengYingProject.fileExtension)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try ImageExporter.saveProject(project, to: tempURL)
        let loaded = try ImageExporter.loadProject(from: tempURL)

        #expect(loaded.id == project.id)
        #expect(loaded.title == "Design Review")
        #expect(loaded.layers.count == 2)
        #expect(loaded.layers[0].arrowStyle == .curved)
        #expect(loaded.layers[1].counterNumber == 2)
        #expect(loaded.background.gradientID == "g04")
        #expect(loaded.transform.flipHorizontal == true)

        let restoredImage = ImageExporter.loadCGImage(from: loaded.baseImagePNGData)
        #expect(restoredImage?.width == 240)
        #expect(restoredImage?.height == 160)
    }
}

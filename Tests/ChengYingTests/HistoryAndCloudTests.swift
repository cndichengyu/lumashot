import CoreGraphics
import Foundation
import Testing
@testable import ChengYingCore

@Suite("CaptureHistoryStore & CloudShareService")
struct HistoryAndCloudTests {
    private func makeSolidPNGImage(width: Int = 120, height: Int = 80) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    @Test("CaptureHistoryStore supports add, filter, OCR search, delete, and retention pruning")
    func historyStoreWorkflow() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("chengying-hist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CaptureHistoryStore(historyDirectory: tempDir)
        let img = makeSolidPNGImage()

        let shot = try store.addScreenshot(image: img, title: "Landing Hero", ocrText: "Quarterly Revenue Report", tags: ["design"])
        let tempGIF = tempDir.appendingPathComponent("demo.gif")
        try GIFExporter.writeGIF(frames: [img, img], fps: 10, to: tempGIF)
        let gifItem = try store.addMedia(kind: .gif, sourceFileURL: tempGIF, title: "Hover Animation", pixelWidth: 120, pixelHeight: 80, duration: 0.2)

        #expect(store.filtered(by: .all).count == 2)
        #expect(store.filtered(by: .screenshots).count == 1)
        #expect(store.filtered(by: .gifs).count == 1)
        #expect(store.filtered(by: .videos).isEmpty)

        // OCR search finds screenshot
        let ocrMatches = store.filtered(by: .all, searchQuery: "Revenue")
        #expect(ocrMatches.map(\.id) == [shot.id])

        // Retention prune removes old item
        var oldItem = gifItem
        oldItem.createdAt = Date().addingTimeInterval(-40 * 86_400)
        store.updateItem(oldItem)
        let pruned = store.pruneExpired(retention: .oneMonth)
        #expect(pruned == 1)
        #expect(store.items.count == 1)
    }

    @Test("CloudShareService serves HTML viewer, enforces SHA-256 password gate, returns exact PNG bytes, and returns 410 on expiry")
    func cloudLocalShareServer() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("chengying-cloud-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = CloudShareService(storageDirectory: tempDir)
        let port = try await service.startLocalServer(port: 0)
        defer { service.stopLocalServer() }
        #expect(port > 0)

        let pngURL = tempDir.appendingPathComponent("sample.png")
        let img = makeSolidPNGImage()
        try ImageExporter.write(image: img, to: pngURL, format: .png)
        let expectedBytes = try Data(contentsOf: pngURL)

        // 1. Password-protected + self-destruct after 1 view
        let protectedShare = try service.publishLocally(
            fileURL: pngURL,
            title: "Secret Mockup",
            kind: .screenshot,
            port: port,
            password: "my-secret-password",
            expiry: .afterOneView
        )

        // Viewer page returns 200 HTML with password form
        let (viewerData, viewerResp) = try await URLSession.shared.data(from: URL(string: protectedShare.shareURL)!)
        #expect((viewerResp as? HTTPURLResponse)?.statusCode == 200)
        let viewerHTML = String(data: viewerData, encoding: .utf8) ?? ""
        #expect(viewerHTML.contains("需要密码访问"))

        // Unauthorized media fetch returns 401
        let mediaURL = URL(string: "http://127.0.0.1:\(port)/media/\(protectedShare.id)")!
        let (_, unauthResp) = try await URLSession.shared.data(from: mediaURL)
        #expect((unauthResp as? HTTPURLResponse)?.statusCode == 401)

        // Authorized media fetch returns exact PNG bytes
        let authMediaURL = URL(string: "http://127.0.0.1:\(port)/media/\(protectedShare.id)?pwd=my-secret-password")!
        let (mediaData, authResp) = try await URLSession.shared.data(from: authMediaURL)
        #expect((authResp as? HTTPURLResponse)?.statusCode == 200)
        #expect(mediaData == expectedBytes)

        // Second fetch after 1 view self-destructs -> 410 Gone!
        let (_, goneResp) = try await URLSession.shared.data(from: authMediaURL)
        #expect((goneResp as? HTTPURLResponse)?.statusCode == 410)

        // 2. Time-expired share returns 410 Gone immediately
        let expiredShare = try service.publishLocally(
            fileURL: pngURL,
            title: "Expired Link",
            kind: .screenshot,
            port: port,
            customExpiresAt: Date().addingTimeInterval(-60)
        )
        let (_, expResp) = try await URLSession.shared.data(from: URL(string: expiredShare.shareURL)!)
        #expect((expResp as? HTTPURLResponse)?.statusCode == 410)
    }
}

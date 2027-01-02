import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Testing
@testable import ChengYingCore

@Suite("GIFExporter & StudioVideoExporter")
struct VideoAndGIFExporterTests {
    /// Synthesizes a real 1.5-second 30fps H.264 MP4 test video using AVAssetWriter.
    private func createSyntheticMP4(at url: URL, width: Int = 320, height: Int = 200, fps: Int = 30, durationSeconds: Double = 1.5) async throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let totalFrames = Int(round(durationSeconds * Double(fps)))
        for i in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            let pixelBuffer = pb!
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            )!
            ctx.setFillColor(CGColor(red: 0.12, green: 0.14, blue: 0.2, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let x = CGFloat(i) / CGFloat(max(totalFrames - 1, 1)) * CGFloat(width - 50)
            ctx.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1))
            ctx.fill(CGRect(x: x, y: 60, width: 50, height: 80))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

            let pts = CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    @Test("Video editor auto-smart-zooms, MP4 export with trim/cut/zoom/cursor/background, and native GIF export")
    func studioMP4AndGIFExport() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("chengying-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let srcMP4 = tempDir.appendingPathComponent("source.mp4")
        try await createSyntheticMP4(at: srcMP4, width: 320, height: 200, fps: 24, durationSeconds: 1.5)

        // Build telemetry with moving cursor and 2 click events
        let cursorSamples = (0..<36).map { i in
            let t = Double(i) / 24.0
            return CursorSample(timestamp: t, normalizedX: 0.2 + 0.6 * (t / 1.5), normalizedY: 0.5, isPressed: i == 10 || i == 24)
        }
        let clicks = [
            ClickTelemetryEvent(timestamp: 0.42, normalizedX: 0.36, normalizedY: 0.5),
            ClickTelemetryEvent(timestamp: 1.0, normalizedX: 0.62, normalizedY: 0.5)
        ]
        let telemetry = RecordingTelemetry(
            captureWidth: 320,
            captureHeight: 200,
            duration: 1.5,
            cursorSamples: cursorSamples,
            clickEvents: clicks
        )

        let autoZooms = StudioVideoExporter.generateAutoSmartZooms(from: telemetry)
        #expect(!autoZooms.isEmpty)

        var project = StudioProject(
            title: "Demo Test",
            videoPath: srcMP4.path,
            telemetry: telemetry,
            trimStart: 0.1,
            trimEnd: 1.4,
            cutSegments: [CutSegment(startTime: 0.6, endTime: 0.8)],
            zoomSegments: autoZooms,
            cursorAppearance: CursorAppearance(showCursor: true, scale: 2.0, style: .pointer, motion: .smooth, pressEffect: true, rippleAnimation: true),
            background: BackgroundConfiguration(enabled: true, kind: .gradient, gradientID: "g01", padding: 48, shadowIntensity: 0.5, cornerRadius: 12),
            motionBlurEnabled: true,
            motionBlurIntensity: 0.4
        )
        project.outputAspectRatio = .ratio16x9

        // 1. Export Studio MP4
        let outMP4 = tempDir.appendingPathComponent("studio_out.mp4")
        try await StudioVideoExporter.export(
            project: project,
            to: outMP4,
            settings: StudioExportSettings(format: .mp4, fps: 15, maxOutputWidth: 480, quality: .standard, aspectRatio: .ratio16x9)
        )

        #expect(FileManager.default.fileExists(atPath: outMP4.path))
        let outAsset = AVURLAsset(url: outMP4)
        let outDuration = try await outAsset.load(.duration).seconds
        let tracks = try await outAsset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        // Trimmed 0.1..1.4 (1.3s) minus 0.2s cut = ~1.1s
        #expect(outDuration > 0.7 && outDuration < 1.35)

        // 2. Export pure native ImageIO GIF
        let outGIF = tempDir.appendingPathComponent("studio_out.gif")
        try await GIFExporter.exportNativeImageIO(
            fromVideoURL: outMP4,
            to: outGIF,
            options: GIFExportOptions(fps: 10, maxWidth: 320, preferFFmpegPalette: false)
        )
        #expect(FileManager.default.fileExists(atPath: outGIF.path))
        let gifSource = CGImageSourceCreateWithURL(outGIF as CFURL, nil)!
        #expect(CGImageSourceGetCount(gifSource) >= 5)
    }
}

import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct StudioExportSettings: Sendable {
    public var format: RecordingFormat
    public var fps: Int
    public var maxOutputWidth: Int
    public var quality: RecordingQuality
    public var aspectRatio: AspectRatioPreset

    public init(
        format: RecordingFormat = .mp4,
        fps: Int = 30,
        maxOutputWidth: Int = 1920,
        quality: RecordingQuality = .high,
        aspectRatio: AspectRatioPreset = .free
    ) {
        self.format = format
        self.fps = max(10, min(fps, 60))
        self.maxOutputWidth = max(320, maxOutputWidth)
        self.quality = quality
        self.aspectRatio = aspectRatio
    }
}

public enum StudioExportError: Error, LocalizedError {
    case unreadableSource(String)
    case writerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableSource(let msg): return "无法读取源录屏文件：\(msg)"
        case .writerFailed(let msg): return "Studio 视频导出失败：\(msg)"
        }
    }
}

/// Hardware-accelerated macOS native video compositor and exporter.
/// Applies trim/cut segments, Smart Zooms with cubic ease-in/out, Natural vs Smooth cursor rendering,
/// click press & ripple animations, directional motion blur, background framing, and optional webcam bubble.
public enum StudioVideoExporter {
    // MARK: - Auto Smart Zoom Generator

    /// Analyzes click telemetry clusters to automatically place smooth Zoom segments on the timeline.
    public static func generateAutoSmartZooms(from telemetry: RecordingTelemetry, defaultScale: Double = 1.75) -> [ZoomSegment] {
        guard !telemetry.clickEvents.isEmpty, telemetry.duration > 0.6 else { return [] }
        let sorted = telemetry.clickEvents.sorted(by: { $0.timestamp < $1.timestamp })

        var clusters: [(start: TimeInterval, end: TimeInterval, x: Double, y: Double)] = []
        let mergeGap: TimeInterval = 2.2

        for click in sorted {
            if let last = clusters.last, click.timestamp - last.end <= mergeGap {
                let updatedEnd = click.timestamp
                let avgX = (last.x + click.normalizedX) * 0.5
                let avgY = (last.y + click.normalizedY) * 0.5
                clusters[clusters.count - 1] = (last.start, updatedEnd, avgX, avgY)
            } else {
                clusters.append((click.timestamp, click.timestamp, click.normalizedX, click.normalizedY))
            }
        }

        return clusters.map { cluster in
            let start = max(0, cluster.start - 0.35)
            let end = min(telemetry.duration, max(cluster.end + 1.15, start + 1.4))
            return ZoomSegment(
                startTime: start,
                endTime: end,
                scale: defaultScale,
                followCursor: true,
                fixedFocusX: cluster.x,
                fixedFocusY: cluster.y
            )
        }
    }

    // MARK: - Timeline Mapping & Smoothing Utilities

    /// Returns kept source time intervals after applying `trimStart..trimEnd` and subtracting `cutSegments`.
    public static func keptTimeRanges(for project: StudioProject) -> [(start: TimeInterval, end: TimeInterval)] {
        let trimS = max(0, project.trimStart)
        let trimE = max(trimS + 0.1, project.trimEnd)
        let sortedCuts = project.cutSegments
            .map { (start: max(trimS, $0.startTime), end: min(trimE, $0.endTime)) }
            .filter { $0.end - $0.start > 0.02 }
            .sorted(by: { $0.start < $1.start })

        var ranges: [(TimeInterval, TimeInterval)] = []
        var cursor = trimS
        for cut in sortedCuts {
            if cut.start > cursor + 0.01 {
                ranges.append((cursor, cut.start))
            }
            cursor = max(cursor, cut.end)
        }
        if trimE > cursor + 0.01 {
            ranges.append((cursor, trimE))
        }
        if ranges.isEmpty {
            ranges.append((trimS, trimE))
        }
        return ranges
    }

    /// Evaluates smooth cursor position in normalized [0,1] coordinates at `time`.
    public static func cursorPosition(
        at time: TimeInterval,
        telemetry: RecordingTelemetry,
        motion: StudioCursorMotion
    ) -> (x: Double, y: Double, isPressed: Bool)? {
        let samples = telemetry.cursorSamples
        guard !samples.isEmpty else { return nil }

        if motion == .natural {
            return interpolateSample(at: time, samples: samples)
        }

        // Smooth motion: Gaussian-weighted moving window over +-0.14s eliminates shaky mouse jitter
        let halfWindow: TimeInterval = 0.14
        let sigma = 0.065
        var sumX = 0.0, sumY = 0.0, weightSum = 0.0
        var nearestPressed = false
        var bestDist = Double.greatestFiniteMagnitude

        for sample in samples {
            let dt = sample.timestamp - time
            if abs(dt) < bestDist {
                bestDist = abs(dt)
                nearestPressed = sample.isPressed
            }
            if abs(dt) <= halfWindow {
                let w = exp(-(dt * dt) / (2.0 * sigma * sigma))
                sumX += sample.normalizedX * w
                sumY += sample.normalizedY * w
                weightSum += w
            }
        }

        if weightSum > 0 {
            return (sumX / weightSum, sumY / weightSum, nearestPressed)
        }
        return interpolateSample(at: time, samples: samples)
    }

    private static func interpolateSample(at time: TimeInterval, samples: [CursorSample]) -> (x: Double, y: Double, isPressed: Bool) {
        guard let first = samples.first, let last = samples.last else { return (0.5, 0.5, false) }
        if time <= first.timestamp { return (first.normalizedX, first.normalizedY, first.isPressed) }
        if time >= last.timestamp { return (last.normalizedX, last.normalizedY, last.isPressed) }

        var lo = 0
        var hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if samples[mid].timestamp <= time {
                lo = mid
            } else {
                hi = mid
            }
        }
        let a = samples[lo]
        let b = samples[hi]
        let span = max(b.timestamp - a.timestamp, 0.0001)
        let t = min(max((time - a.timestamp) / span, 0), 1)
        return (
            a.normalizedX + (b.normalizedX - a.normalizedX) * t,
            a.normalizedY + (b.normalizedY - a.normalizedY) * t,
            a.isPressed || b.isPressed
        )
    }

    /// Evaluates active zoom scale and normalized focus point at `time` with smooth cubic ease-in/out ramps.
    public static func zoomState(
        at time: TimeInterval,
        project: StudioProject
    ) -> (scale: Double, focusX: Double, focusY: Double, velocity: Double) {
        let rampDuration: TimeInterval = 0.35
        for seg in project.zoomSegments {
            if time >= seg.startTime && time <= seg.endTime {
                let dur = max(0.05, seg.endTime - seg.startTime)
                let ramp = min(rampDuration, dur * 0.35)
                let factor: Double
                let velocity: Double

                if time < seg.startTime + ramp {
                    let u = (time - seg.startTime) / ramp
                    factor = cubicEaseInOut(u)
                    velocity = 6 * u * (1 - u) * (seg.scale - 1.0)
                } else if time > seg.endTime - ramp {
                    let u = (seg.endTime - time) / ramp
                    factor = cubicEaseInOut(u)
                    velocity = 6 * u * (1 - u) * (seg.scale - 1.0)
                } else {
                    factor = 1.0
                    velocity = 0.0
                }

                let scale = 1.0 + (seg.scale - 1.0) * factor
                var fx = seg.fixedFocusX
                var fy = seg.fixedFocusY
                if seg.followCursor, let pos = cursorPosition(at: time, telemetry: project.telemetry, motion: .smooth) {
                    fx = pos.x
                    fy = pos.y
                }
                return (scale, fx, fy, velocity)
            }
        }
        return (1.0, 0.5, 0.5, 0.0)
    }

    private static func cubicEaseInOut(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    // MARK: - Single Frame Compositor (Used by both Live Preview and Full Export!)

    public static func renderStudioFrame(
        sourceFrame: CGImage,
        webcamFrame: CGImage? = nil,
        at sourceTime: TimeInterval,
        project: StudioProject,
        outputSize: CGSize
    ) -> CGImage? {
        autoreleasepool {
            renderStudioFrameImpl(
                sourceFrame: sourceFrame,
                webcamFrame: webcamFrame,
                at: sourceTime,
                project: project,
                outputSize: outputSize
            )
        }
    }

    private static func renderStudioFrameImpl(
        sourceFrame: CGImage,
        webcamFrame: CGImage? = nil,
        at sourceTime: TimeInterval,
        project: StudioProject,
        outputSize: CGSize
    ) -> CGImage? {
        let outW = max(2, Int(round(outputSize.width)))
        let outH = max(2, Int(round(outputSize.height)))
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

        // 1. Background
        if project.background.enabled && project.background.kind != .none {
            BackgroundRenderer.drawBackground(in: ctx, rect: canvasRect, configuration: project.background)
        } else {
            ctx.setFillColor(CGColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1.0))
            ctx.fill(canvasRect)
        }

        // 2. Compute video stage rect inside padding
        let padFraction = project.background.enabled ? min(project.background.padding / 900.0, 0.16) : 0
        let padX = CGFloat(outW) * padFraction
        let padY = CGFloat(outH) * padFraction
        let availW = max(32, CGFloat(outW) - padX * 2)
        let availH = max(32, CGFloat(outH) - padY * 2)

        let srcW = CGFloat(sourceFrame.width)
        let srcH = CGFloat(sourceFrame.height)
        let fitScale = min(availW / max(srcW, 1), availH / max(srcH, 1))
        let stageW = srcW * fitScale
        let stageH = srcH * fitScale
        let stageX = padX + (availW - stageW) * project.background.alignment.horizontalFactor
        let stageY = padY + (availH - stageH) * (1.0 - project.background.alignment.verticalFactor)
        let stageRect = CGRect(x: stageX, y: stageY, width: stageW, height: stageH)

        let corner = project.background.enabled ? min(project.background.cornerRadius * fitScale, min(stageW, stageH) * 0.25) : 0
        let stagePath = CGPath(roundedRect: stageRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        // Drop shadow under video stage
        if project.background.enabled && project.background.shadowIntensity > 0.01 {
            let intensity = min(max(project.background.shadowIntensity, 0), 1)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -CGFloat(10 + intensity * 20)),
                blur: CGFloat(16 + intensity * 42),
                color: CGColor(red: 0, green: 0, blue: 0, alpha: CGFloat(0.22 + intensity * 0.4))
            )
            ctx.addPath(stagePath)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 3. Apply Smart Zoom crop & optional Motion Blur
        let zoom = zoomState(at: sourceTime, project: project)
        let zoomScale = CGFloat(zoom.scale)
        let cropW = srcW / zoomScale
        let cropH = srcH / zoomScale
        let desiredCenterX = CGFloat(zoom.focusX) * srcW
        let desiredCenterY = CGFloat(zoom.focusY) * srcH
        let cropX = min(max(desiredCenterX - cropW * 0.5, 0), max(0, srcW - cropW))
        let cropY = min(max(desiredCenterY - cropH * 0.5, 0), max(0, srcH - cropH))
        let cropRectTL = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)

        var zoomedFrame = sourceFrame.cropping(to: cropRectTL.integral) ?? sourceFrame

        if project.motionBlurEnabled && zoom.velocity > 0.12 {
            let blurRadius = CGFloat(min(zoom.velocity * project.motionBlurIntensity * 14.0, 14.0))
            if blurRadius > 0.8 {
                let extent = CGRect(x: 0, y: 0, width: zoomedFrame.width, height: zoomedFrame.height)
                let ci = CIImage(cgImage: zoomedFrame)
                    .clampedToExtent()
                    .applyingFilter("CIMotionBlur", parameters: [
                        kCIInputRadiusKey: blurRadius,
                        kCIInputAngleKey: 0.0
                    ])
                    .cropped(to: extent)
                if let blurred = RenderMemoryPool.sharedCIContext.createCGImage(ci, from: extent) {
                    zoomedFrame = blurred
                }
            }
        }

        ctx.saveGState()
        ctx.addPath(stagePath)
        ctx.clip()
        ctx.draw(zoomedFrame, in: stageRect)

        // 4. Render click ripples & custom scaled smooth cursor inside stage
        if project.cursorAppearance.rippleAnimation {
            drawClickRipples(
                at: sourceTime,
                telemetry: project.telemetry,
                appearance: project.cursorAppearance,
                cropRectTL: cropRectTL,
                srcSize: CGSize(width: srcW, height: srcH),
                stageRect: stageRect,
                in: ctx
            )
        }

        if project.cursorAppearance.showCursor,
           let cursorPos = cursorPosition(at: sourceTime, telemetry: project.telemetry, motion: project.cursorAppearance.motion) {
            let absX = CGFloat(cursorPos.x) * srcW
            let absY = CGFloat(cursorPos.y) * srcH
            let relX = (absX - cropRectTL.minX) / max(cropRectTL.width, 1)
            let relY = (absY - cropRectTL.minY) / max(cropRectTL.height, 1)
            if relX >= -0.05 && relX <= 1.05 && relY >= -0.05 && relY <= 1.05 {
                let ptCG = CGPoint(
                    x: stageRect.minX + relX * stageRect.width,
                    y: stageRect.maxY - relY * stageRect.height
                )
                drawCustomCursor(
                    at: ptCG,
                    appearance: project.cursorAppearance,
                    isPressed: cursorPos.isPressed,
                    stageScale: fitScale,
                    in: ctx
                )
            }
        }
        ctx.restoreGState()

        // 5. Optional Webcam bubble overlay
        if project.webcamOverlay.enabled, let webcamFrame {
            drawWebcamBubble(webcamFrame, config: project.webcamOverlay, in: ctx, canvasRect: canvasRect)
        }

        return ctx.makeImage()
    }

    // MARK: - Full Hardware-Accelerated Export (MP4 or GIF)

    public static func export(
        project: StudioProject,
        to destinationURL: URL,
        settings: StudioExportSettings = StudioExportSettings(),
        progress: ((Double) -> Void)? = nil
    ) async throws {
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let asset = AVURLAsset(url: project.videoURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw StudioExportError.unreadableSource("Source video contains no video track.")
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let transformedSize = naturalSize.applying(preferredTransform)
        let srcW = abs(transformedSize.width)
        let srcH = abs(transformedSize.height)

        // Compute output resolution
        let baseW = min(CGFloat(settings.maxOutputWidth), max(srcW, 320))
        let ratio = settings.aspectRatio.ratio ?? (srcW / max(srcH, 1))
        let outW = makeEven(Int(round(baseW)))
        let outH = makeEven(max(2, Int(round(CGFloat(outW) / max(ratio, 0.2)))))
        let outputSize = CGSize(width: outW, height: outH)

        // Build list of source timestamps to render across kept ranges
        let ranges = keptTimeRanges(for: project)
        let frameDuration = 1.0 / Double(settings.fps)
        var timelineSamples: [(outputTime: TimeInterval, sourceTime: TimeInterval)] = []
        var outTime: TimeInterval = 0
        for range in ranges {
            var t = range.start
            while t < range.end - 0.001 {
                timelineSamples.append((outputTime: outTime, sourceTime: t))
                t += frameDuration
                outTime += frameDuration
            }
        }
        guard !timelineSamples.isEmpty else {
            throw StudioExportError.unreadableSource("Timeline has zero output duration.")
        }

        // If exporting directly to GIF, stream rendered frames directly to CGImageDestination (O(1) RAM)
        if settings.format == .gif {
            defer { RenderMemoryPool.purgeCaches() }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)

            guard let destination = CGImageDestinationCreateWithURL(
                destinationURL as CFURL,
                UTType.gif.identifier as CFString,
                timelineSamples.count,
                nil
            ) else {
                throw StudioExportError.writerFailed("Failed to create GIF destination")
            }
            CGImageDestinationSetProperties(destination, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
            ] as CFDictionary)
            let delay = 1.0 / Double(max(1, settings.fps))
            let frameProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay
                ]
            ]

            for (i, sample) in timelineSamples.enumerated() {
                autoreleasepool {
                    let cm = CMTime(seconds: sample.sourceTime, preferredTimescale: 600)
                    if let srcCG = try? generator.copyCGImage(at: cm, actualTime: nil),
                       let rendered = renderStudioFrame(sourceFrame: srcCG, at: sample.sourceTime, project: project, outputSize: outputSize) {
                        CGImageDestinationAddImage(destination, rendered, frameProps as CFDictionary)
                    }
                }
                progress?(Double(i + 1) / Double(timelineSamples.count) * 0.94)
            }
            guard CGImageDestinationFinalize(destination) else {
                throw StudioExportError.writerFailed("Failed to finalize Studio GIF")
            }
            progress?(1.0)
            return
        }

        // MP4 Export via AVAssetWriter (Hardware H.264)
        let tempVideoURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString)_video_only.mp4")
        defer { try? FileManager.default.removeItem(at: tempVideoURL) }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        let writer = try AVAssetWriter(outputURL: tempVideoURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: settings.quality.bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: settings.fps
            ]
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outW,
            kCVPixelBufferHeightKey as String: outH,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )
        writer.add(writerInput)

        guard writer.startWriting() else {
            throw StudioExportError.writerFailed(writer.error?.localizedDescription ?? "Failed to start AVAssetWriter")
        }
        writer.startSession(atSourceTime: .zero)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)

        let webcamGenerator: AVAssetImageGenerator? = project.webcamURL.map {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: $0))
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
            return gen
        }

        defer { RenderMemoryPool.purgeCaches() }

        for (i, sample) in timelineSamples.enumerated() {
            while !writerInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            autoreleasepool {
                let srcCM = CMTime(seconds: sample.sourceTime, preferredTimescale: 600)
                guard let srcCG = try? generator.copyCGImage(at: srcCM, actualTime: nil) else { return }
                let camCG = project.webcamOverlay.enabled ? (try? webcamGenerator?.copyCGImage(at: srcCM, actualTime: nil)) : nil

                guard let rendered = renderStudioFrame(
                    sourceFrame: srcCG,
                    webcamFrame: camCG,
                    at: sample.sourceTime,
                    project: project,
                    outputSize: outputSize
                ) else { return }

                if let pool = adaptor.pixelBufferPool, let pixelBuffer = makePixelBuffer(from: rendered, pool: pool, width: outW, height: outH) {
                    let pts = CMTime(seconds: sample.outputTime, preferredTimescale: 600)
                    adaptor.append(pixelBuffer, withPresentationTime: pts)
                }
            }
            progress?(Double(i + 1) / Double(timelineSamples.count) * 0.88)
        }

        writerInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw StudioExportError.writerFailed(writer.error?.localizedDescription ?? "Writer did not complete")
        }

        // Mux trimmed/cut audio tracks if present and audible
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        if !audioTracks.isEmpty && (project.systemAudioVolume > 0.01 || project.micVolume > 0.01) {
            try await muxAudio(
                renderedVideoURL: tempVideoURL,
                sourceAsset: asset,
                keptRanges: ranges,
                volume: Float(max(project.systemAudioVolume, project.micVolume)),
                destinationURL: destinationURL
            )
        } else {
            try FileManager.default.moveItem(at: tempVideoURL, to: destinationURL)
        }

        progress?(1.0)
    }

    // MARK: - Cursor, Click Ripple, Webcam & PixelBuffer Helpers

    private static func drawClickRipples(
        at time: TimeInterval,
        telemetry: RecordingTelemetry,
        appearance: CursorAppearance,
        cropRectTL: CGRect,
        srcSize: CGSize,
        stageRect: CGRect,
        in ctx: CGContext
    ) {
        let rippleDuration: TimeInterval = 0.48
        for click in telemetry.clickEvents {
            let age = time - click.timestamp
            guard age >= 0 && age <= rippleDuration else { continue }
            let progress = age / rippleDuration
            let radius = CGFloat(10.0 + progress * 34.0 * appearance.scale)
            let alpha = CGFloat((1.0 - progress) * 0.78)

            let absX = CGFloat(click.normalizedX) * srcSize.width
            let absY = CGFloat(click.normalizedY) * srcSize.height
            let relX = (absX - cropRectTL.minX) / max(cropRectTL.width, 1)
            let relY = (absY - cropRectTL.minY) / max(cropRectTL.height, 1)
            let pt = CGPoint(x: stageRect.minX + relX * stageRect.width, y: stageRect.maxY - relY * stageRect.height)

            ctx.saveGState()
            let rect = CGRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2)
            ctx.setStrokeColor(appearance.clickColor.withAlpha(Double(alpha)).cgColor)
            ctx.setLineWidth(max(2.5, CGFloat(3.5 * appearance.scale * (1.0 - progress * 0.5))))
            ctx.strokeEllipse(in: rect)
            ctx.restoreGState()
        }
    }

    private static func drawCustomCursor(
        at point: CGPoint,
        appearance: CursorAppearance,
        isPressed: Bool,
        stageScale: CGFloat,
        in ctx: CGContext
    ) {
        let pressMultiplier: CGFloat = (appearance.pressEffect && isPressed) ? 0.84 : 1.0
        let scale = max(0.7, CGFloat(appearance.scale) * max(stageScale, 0.75) * pressMultiplier)

        ctx.saveGState()
        ctx.translateBy(x: point.x, y: point.y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 5, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.42))

        switch appearance.style {
        case .pointer:
            let path = CGMutablePath()
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 0, y: -22))
            path.addLine(to: CGPoint(x: 5.5, y: -17))
            path.addLine(to: CGPoint(x: 9.5, y: -25))
            path.addLine(to: CGPoint(x: 13.0, y: -23.5))
            path.addLine(to: CGPoint(x: 9.0, y: -15.5))
            path.addLine(to: CGPoint(x: 16.0, y: -15.5))
            path.closeSubpath()

            ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
            ctx.setLineWidth(1.8)
            ctx.addPath(path)
            ctx.strokePath()

        case .hand:
            let circle = CGRect(x: -10, y: -10, width: 20, height: 20)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(appearance.clickColor.cgColor)
            ctx.setLineWidth(2.4)
            ctx.strokeEllipse(in: circle)
            let dot = CGRect(x: -3, y: -3, width: 6, height: 6)
            ctx.setFillColor(appearance.clickColor.cgColor)
            ctx.fillEllipse(in: dot)

        case .circle:
            let r: CGFloat = 11
            let rect = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
            ctx.setFillColor(appearance.clickColor.withAlpha(0.75).cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
            ctx.setLineWidth(2.2)
            ctx.strokeEllipse(in: rect)
        }

        ctx.restoreGState()
    }

    private static func drawWebcamBubble(
        _ webcamFrame: CGImage,
        config: WebcamOverlayConfig,
        in ctx: CGContext,
        canvasRect: CGRect
    ) {
        let margin = min(canvasRect.width, canvasRect.height) * 0.04
        let size = min(canvasRect.width, canvasRect.height) * CGFloat(min(max(config.sizeFraction, 0.1), 0.5))

        let bubbleRect: CGRect
        switch config.position {
        case .bottomLeft:
            bubbleRect = CGRect(x: margin, y: margin, width: size, height: size)
        case .bottomRight:
            bubbleRect = CGRect(x: canvasRect.maxX - size - margin, y: margin, width: size, height: size)
        case .topLeft:
            bubbleRect = CGRect(x: margin, y: canvasRect.maxY - size - margin, width: size, height: size)
        case .topRight:
            bubbleRect = CGRect(x: canvasRect.maxX - size - margin, y: canvasRect.maxY - size - margin, width: size, height: size)
        case .fullscreen:
            bubbleRect = canvasRect.insetBy(dx: margin, dy: margin)
        }

        let radius = config.shape == .circle ? min(bubbleRect.width, bubbleRect.height) * 0.5 : 22
        let path = CGPath(roundedRect: bubbleRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if config.mirrored {
            ctx.translateBy(x: bubbleRect.midX, y: bubbleRect.midY)
            ctx.scaleBy(x: -1, y: 1)
            ctx.translateBy(x: -bubbleRect.midX, y: -bubbleRect.midY)
        }
        let imgW = CGFloat(webcamFrame.width)
        let imgH = CGFloat(webcamFrame.height)
        let scale = max(bubbleRect.width / max(imgW, 1), bubbleRect.height / max(imgH, 1))
        let drawW = imgW * scale
        let drawH = imgH * scale
        let drawRect = CGRect(x: bubbleRect.midX - drawW * 0.5, y: bubbleRect.midY - drawH * 0.5, width: drawW, height: drawH)
        ctx.draw(webcamFrame, in: drawRect)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
        ctx.setLineWidth(2.0)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func makePixelBuffer(from image: CGImage, pool: CVPixelBufferPool, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
              let pixelBuffer = buffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixelBuffer
    }

    private static func muxAudio(
        renderedVideoURL: URL,
        sourceAsset: AVURLAsset,
        keptRanges: [(start: TimeInterval, end: TimeInterval)],
        volume: Float,
        destinationURL: URL
    ) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: renderedVideoURL)

        if let vTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
           let compV = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let vDur = try await videoAsset.load(.duration)
            try compV.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vTrack, at: .zero)
        }

        let audioTracks = try await sourceAsset.loadTracks(withMediaType: .audio)
        var audioParams: [AVMutableAudioMixInputParameters] = []
        for srcAudio in audioTracks {
            guard let compA = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                continue
            }
            var insertAt: CMTime = .zero
            for r in keptRanges {
                let cmRange = CMTimeRange(
                    start: CMTime(seconds: r.start, preferredTimescale: 600),
                    duration: CMTime(seconds: max(0.01, r.end - r.start), preferredTimescale: 600)
                )
                try? compA.insertTimeRange(cmRange, of: srcAudio, at: insertAt)
                insertAt = CMTimeAdd(insertAt, cmRange.duration)
            }
            let params = AVMutableAudioMixInputParameters(track: compA)
            params.setVolume(volume, at: .zero)
            audioParams.append(params)
        }

        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            try FileManager.default.moveItem(at: renderedVideoURL, to: destinationURL)
            return
        }
        if !audioParams.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioParams
            exportSession.audioMix = mix
        }
        exportSession.outputURL = destinationURL
        exportSession.outputFileType = .mp4
        await exportSession.export()
        if exportSession.status != .completed {
            try FileManager.default.moveItem(at: renderedVideoURL, to: destinationURL)
        }
    }

    private static func makeEven(_ value: Int) -> Int {
        value % 2 == 0 ? value : value + 1
    }
}

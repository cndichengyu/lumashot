import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GIFExporterError: Error, LocalizedError {
    case emptyFrames
    case destinationFailed
    case ffmpegFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyFrames: return "没有可用于导出 GIF 的视频帧。"
        case .destinationFailed: return "创建动态 GIF 文件失败。"
        case .ffmpegFailed(let msg): return "通过 ffmpeg 编码 GIF 失败：\(msg)"
        }
    }
}

public struct GIFExportOptions: Sendable {
    public var fps: Int
    public var maxWidth: Int
    public var preferFFmpegPalette: Bool

    public init(fps: Int = 15, maxWidth: Int = 1280, preferFFmpegPalette: Bool = true) {
        self.fps = max(5, min(fps, 30))
        self.maxWidth = max(160, maxWidth)
        self.preferFFmpegPalette = preferFFmpegPalette
    }
}

/// Converts MP4/MOV recordings or CGImage frame arrays into crisp, lightweight animated GIFs.
/// Uses ffmpeg two-pass palettegen/paletteuse when available for optimal dithering, with a pure
/// native Apple ImageIO (`CGImageDestination`) implementation always available as fallback.
public enum GIFExporter {
    public static let ffmpegPath = "/opt/homebrew/bin/ffmpeg"

    public static func exportGIF(
        fromVideoURL videoURL: URL,
        to destinationURL: URL,
        options: GIFExportOptions = GIFExportOptions(),
        progress: ((Double) -> Void)? = nil
    ) async throws {
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if options.preferFFmpegPalette && FileManager.default.isExecutableFile(atPath: ffmpegPath) {
            do {
                try await exportWithFFmpeg(videoURL: videoURL, to: destinationURL, options: options)
                progress?(1.0)
                return
            } catch {
                // Fall back seamlessly to pure native ImageIO encoder
            }
        }

        try await exportNativeImageIO(fromVideoURL: videoURL, to: destinationURL, options: options, progress: progress)
    }

    public static func exportNativeImageIO(
        fromVideoURL videoURL: URL,
        to destinationURL: URL,
        options: GIFExportOptions = GIFExportOptions(),
        progress: ((Double) -> Void)? = nil
    ) async throws {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0 else { throw GIFExporterError.emptyFrames }

        let frameCount = max(1, Int(ceil(duration * Double(options.fps))))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.maximumSize = CGSize(width: options.maxWidth, height: options.maxWidth)

        // Stream frames directly to CGImageDestination inside autoreleasepool -> O(1) constant RAM!
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            frameCount,
            nil
        ) else {
            throw GIFExporterError.destinationFailed
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let delay = 1.0 / Double(max(1, options.fps))
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ]

        var writtenFrames = 0
        let step = duration / Double(frameCount)
        for idx in 0..<frameCount {
            autoreleasepool {
                let t = CMTime(seconds: Double(idx) * step, preferredTimescale: 600)
                if let cg = try? generator.copyCGImage(at: t, actualTime: nil) {
                    CGImageDestinationAddImage(destination, cg, frameProperties as CFDictionary)
                    writtenFrames += 1
                }
            }
            progress?(Double(idx + 1) / Double(frameCount) * 0.92)
        }

        guard writtenFrames > 0 else { throw GIFExporterError.emptyFrames }
        guard CGImageDestinationFinalize(destination) else {
            throw GIFExporterError.destinationFailed
        }
        progress?(1.0)
    }

    public static func writeGIF(frames: [CGImage], fps: Int, to destinationURL: URL) throws {
        guard !frames.isEmpty else { throw GIFExporterError.emptyFrames }
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw GIFExporterError.destinationFailed
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let delay = 1.0 / Double(max(1, fps))
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ]

        for frame in frames {
            CGImageDestinationAddImage(destination, frame, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw GIFExporterError.destinationFailed
        }
    }

    private static func exportWithFFmpeg(videoURL: URL, to destinationURL: URL, options: GIFExportOptions) async throws {
        try await Task.detached(priority: .userInitiated) {
            let filter = "fps=\(options.fps),scale='min(\(options.maxWidth),iw)':-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=256:stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=3"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ffmpegPath)
            proc.arguments = [
                "-y",
                "-i", videoURL.path,
                "-vf", filter,
                "-loop", "0",
                destinationURL.path
            ]
            let stderr = Pipe()
            proc.standardError = stderr
            proc.standardOutput = Pipe()
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus != 0 {
                let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "exit \(proc.terminationStatus)"
                throw GIFExporterError.ffmpegFailed(err)
            }
        }.value
    }
}

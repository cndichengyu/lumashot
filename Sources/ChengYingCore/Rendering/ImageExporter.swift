import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageExporterError: Error, LocalizedError {
    case encodingFailed
    case writeFailed(String)
    case invalidImageData

    public var errorDescription: String? {
        switch self {
        case .encodingFailed: return "图像编码失败。"
        case .writeFailed(let msg): return "文件写入失败：\(msg)"
        case .invalidImageData: return "图像数据无效或已损坏。"
        }
    }
}

public enum ImageExporter {
    public static func pngData(from image: CGImage) -> Data? {
        encode(image: image, format: .png, quality: 1.0)
    }

    public static func encode(image: CGImage, format: ImageExportFormat, quality: Double = 0.92) -> Data? {
        let data = NSMutableData()
        let utType: UTType
        switch format {
        case .png: utType = .png
        case .jpeg: utType = .jpeg
        case .tiff: utType = .tiff
        case .heic: utType = .heic
        }

        guard let destination = CGImageDestinationCreateWithData(data, utType.identifier as CFString, 1, nil) else {
            return nil
        }

        var options: [CFString: Any] = [:]
        if format == .jpeg || format == .heic {
            options[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.1), 1.0)
        }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    public static func exportPDF(image: CGImage, to url: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ImageExporterError.writeFailed("Unable to create PDF context")
        }
        ctx.beginPDFPage(nil)
        ctx.draw(image, in: mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()
    }

    public static func write(image: CGImage, to url: URL, format: ImageExportFormat = .png, quality: Double = 0.92) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = encode(image: image, format: format, quality: quality) else {
            throw ImageExporterError.encodingFailed
        }
        try data.write(to: url, options: .atomic)
    }

    public static func loadCGImage(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func loadCGImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Creates a crisp aspect-preserving thumbnail CGImage for Capture History & floating preview cards.
    public static func makeThumbnail(from image: CGImage, maxPixelDimension: Int = 420) -> CGImage? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1.0, CGFloat(maxPixelDimension) / max(w, h))
        let outW = max(1, Int(round(w * scale)))
        let outH = max(1, Int(round(h * scale)))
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
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        return ctx.makeImage()
    }

    // MARK: - Editable .chengying Project Serialization

    public static func saveProject(_ project: ChengYingProject, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var mutable = project
        mutable.updatedAt = Date()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(mutable)
        try data.write(to: url, options: .atomic)
    }

    public static func loadProject(from url: URL) throws -> ChengYingProject {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ChengYingProject.self, from: data)
    }

    /// Copies a CGImage to the macOS general pasteboard (as PNG + TIFF for universal app compatibility).
    public static func copyToPasteboard(image: CGImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        if let png = pngData(from: image) {
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            if let tiff = nsImage.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
            pasteboard.writeObjects([item])
        } else {
            pasteboard.writeObjects([nsImage])
        }
    }
}

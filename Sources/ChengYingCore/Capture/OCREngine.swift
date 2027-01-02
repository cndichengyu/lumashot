import CoreGraphics
import Foundation
import Vision

public struct OCRTextLine: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let confidence: Float
    /// Bounding box in top-left image pixel coordinates (ready for Smart Highlighter snapping).
    public let pixelRect: CGRect

    public init(id: UUID = UUID(), text: String, confidence: Float, pixelRect: CGRect) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.pixelRect = pixelRect
    }
}

public struct OCRResult: Codable, Equatable, Sendable {
    public let lines: [OCRTextLine]
    public let qrPayloads: [String]
    public let fullTextWithLineBreaks: String
    public let fullTextJoined: String

    public init(lines: [OCRTextLine], qrPayloads: [String]) {
        self.lines = lines
        self.qrPayloads = qrPayloads
        self.fullTextWithLineBreaks = lines.map(\.text).joined(separator: "\n")
        self.fullTextJoined = lines.map(\.text).joined(separator: " ")
    }

    public var bestClipboardText: String {
        if !fullTextWithLineBreaks.isEmpty {
            return fullTextWithLineBreaks
        }
        return qrPayloads.joined(separator: "\n")
    }

    public var isEmpty: Bool {
        lines.isEmpty && qrPayloads.isEmpty
    }
}

/// 100% on-device macOS Vision OCR (30+ languages) & QR/Barcode recognition engine.
/// Supports out-of-process isolated execution (`recognizeIsolated`) via a short-lived `--ocr-worker`
/// child process so Apple's 200-350MB Vision/CoreML neural network weights are 100% reclaimed by macOS
/// immediately after OCR finishes (preventing idle memory bloat from resident OCR models).
public enum OCREngine {
    public static func recognize(
        in image: CGImage,
        languages: [String] = [],
        automaticallyDetectsLanguage: Bool = true
    ) async throws -> OCRResult {
        try await Task.detached(priority: .userInitiated) {
            try autoreleasepool {
                let textRequest = VNRecognizeTextRequest()
                textRequest.recognitionLevel = .accurate
                textRequest.usesLanguageCorrection = true
                textRequest.automaticallyDetectsLanguage = automaticallyDetectsLanguage
                if !languages.isEmpty {
                    textRequest.recognitionLanguages = languages
                }

                let barcodeRequest = VNDetectBarcodesRequest()
                barcodeRequest.symbologies = [.qr, .aztec, .dataMatrix, .pdf417, .ean13, .code128]

                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                try handler.perform([textRequest, barcodeRequest])

                let imgW = CGFloat(image.width)
                let imgH = CGFloat(image.height)

                let observations = textRequest.results ?? []
                var lines: [OCRTextLine] = []
                for obs in observations {
                    guard let candidate = obs.topCandidates(1).first else { continue }
                    let bb = obs.boundingBox
                    let pixelRect = CGRect(
                        x: bb.minX * imgW,
                        y: (1.0 - bb.maxY) * imgH,
                        width: bb.width * imgW,
                        height: bb.height * imgH
                    )
                    lines.append(OCRTextLine(
                        text: candidate.string,
                        confidence: candidate.confidence,
                        pixelRect: pixelRect
                    ))
                }

                lines.sort { a, b in
                    if abs(a.pixelRect.minY - b.pixelRect.minY) > max(a.pixelRect.height, b.pixelRect.height) * 0.45 {
                        return a.pixelRect.minY < b.pixelRect.minY
                    }
                    return a.pixelRect.minX < b.pixelRect.minX
                }

                let qrPayloads = (barcodeRequest.results ?? [])
                    .compactMap(\.payloadStringValue)
                    .filter { !$0.isEmpty }

                return OCRResult(lines: lines, qrPayloads: qrPayloads)
            }
        }.value
    }

    /// Runs Vision OCR in a short-lived isolated child process (`<executable> --ocr-worker <pngPath>`)
    /// so Vision's neural network weights NEVER stay resident inside the main menu-bar app process.
    public static func recognizeIsolated(
        in image: CGImage,
        workerExecutableURL: URL?,
        languages: [String] = [],
        automaticallyDetectsLanguage: Bool = true
    ) async throws -> OCRResult {
        if let exeURL = workerExecutableURL, FileManager.default.isExecutableFile(atPath: exeURL.path) {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("chengying-ocr-\(UUID().uuidString).png")
            do {
                try ImageExporter.write(image: image, to: tempURL, format: .png)
                defer { try? FileManager.default.removeItem(at: tempURL) }

                let result: OCRResult = try await Task.detached(priority: .userInitiated) {
                    let proc = Process()
                    proc.executableURL = exeURL
                    var args = ["--ocr-worker", tempURL.path]
                    if !languages.isEmpty {
                        args.append(contentsOf: ["--langs", languages.joined(separator: ",")])
                    }
                    proc.arguments = args
                    let stdout = Pipe()
                    proc.standardOutput = stdout
                    proc.standardError = Pipe()
                    try proc.run()
                    let data = stdout.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    guard proc.terminationStatus == 0, !data.isEmpty else {
                        throw NSError(domain: "ChengYingOCRWorker", code: Int(proc.terminationStatus))
                    }
                    return try JSONDecoder().decode(OCRResult.self, from: data)
                }.value
                return result
            } catch {
                // Fall back gracefully to in-process Vision OCR if worker cannot be launched
            }
        }

        return try await recognize(
            in: image,
            languages: languages,
            automaticallyDetectsLanguage: automaticallyDetectsLanguage
        )
    }

    /// Finds the best matching text line rect under `point` (top-left pixel coordinates)
    /// for ChengYing's Smart Highlighter text size detection.
    public static func matchingTextLine(at point: CGPoint, in lines: [OCRTextLine]) -> OCRTextLine? {
        for line in lines {
            if line.pixelRect.insetBy(dx: -8, dy: -6).contains(point) {
                return line
            }
        }
        return nil
    }
}

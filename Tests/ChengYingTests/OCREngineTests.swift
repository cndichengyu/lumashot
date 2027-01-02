import AppKit
import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import ChengYingCore

@Suite("OCREngine (On-Device Vision OCR & QR Code)")
struct OCREngineTests {
    private func renderTextImage(_ text: String, width: Int = 720, height: Int = 200) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 44, weight: .bold),
            .foregroundColor: NSColor.black
        ]
        NSAttributedString(string: text, attributes: attrs).draw(at: CGPoint(x: 40, y: 65))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    private func renderQRImage(payload: String) -> CGImage {
        let filter = CIFilter(name: "CIQRCodeGenerator")!
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        let output = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 10, y: 10))

        // Add white quiet zone around QR code so Vision detects it cleanly
        let paddedW = Int(output.extent.width) + 80
        let paddedH = Int(output.extent.height) + 80
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: paddedW, height: paddedH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: paddedW, height: paddedH))

        let ciCtx = CIContext()
        let qrCG = ciCtx.createCGImage(output, from: output.extent)!
        ctx.draw(qrCG, in: CGRect(x: 40, y: 40, width: qrCG.width, height: qrCG.height))
        return ctx.makeImage()!
    }

    @Test("On-device Vision OCR extracts crisp text and line bounding boxes")
    func recognizePrintedText() async throws {
        let img = renderTextImage("ChengYing Native 2026")
        let result = try await OCREngine.recognize(in: img, languages: ["en-US"])

        #expect(!result.lines.isEmpty)
        #expect(result.fullTextJoined.localizedCaseInsensitiveContains("ChengYing"))
        #expect(result.fullTextJoined.contains("2026"))

        // Verify Smart Highlighter line lookup finds the recognized line
        let line = result.lines[0]
        let center = CGPoint(x: line.pixelRect.midX, y: line.pixelRect.midY)
        let matched = OCREngine.matchingTextLine(at: center, in: result.lines)
        #expect(matched?.id == line.id)
    }

    @Test("On-device Vision scanner decodes QR codes")
    func recognizeQRCode() async throws {
        let expectedURL = "https://github.com/cndichengyu/chengying/native-test"
        let qrImage = renderQRImage(payload: expectedURL)
        let result = try await OCREngine.recognize(in: qrImage)

        #expect(result.qrPayloads.contains(expectedURL))
    }
}

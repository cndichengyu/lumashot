import AppKit
import ChengYingCore
import Foundation

// Out-of-process isolated OCR worker mode:
// Runs Vision OCR + QR detection in a short-lived child process and exits immediately
// so macOS reclaims 100% of Apple Vision's 200-350MB neural network weights instantly.
if let workerIdx = CommandLine.arguments.firstIndex(of: "--ocr-worker") {
    let args = CommandLine.arguments
    guard workerIdx + 1 < args.count else {
        fputs("Missing image path for --ocr-worker\n", stderr)
        exit(2)
    }
    let imagePath = args[workerIdx + 1]
    var langs: [String] = []
    if let langIdx = args.firstIndex(of: "--langs"), langIdx + 1 < args.count {
        langs = args[langIdx + 1].split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    guard let cg = ImageExporter.loadCGImage(from: URL(fileURLWithPath: imagePath)) else {
        fputs("Failed to load image at \(imagePath)\n", stderr)
        exit(3)
    }

    let sema = DispatchSemaphore(value: 0)
    var exitCode: Int32 = 0
    Task.detached {
        do {
            let result = try await OCREngine.recognize(in: cg, languages: langs)
            let data = try JSONEncoder().encode(result)
            FileHandle.standardOutput.write(data)
            exitCode = 0
        } catch {
            fputs("OCR worker error: \(error.localizedDescription)\n", stderr)
            exitCode = 4
        }
        sema.signal()
    }
    sema.wait()
    exit(exitCode)
}

let isSelfCheck = CommandLine.arguments.contains("--self-check")
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate(selfCheckMode: isSelfCheck)
    app.delegate = delegate
    app.run()
}

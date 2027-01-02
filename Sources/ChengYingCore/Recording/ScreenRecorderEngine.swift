import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

public enum RecorderState: Equatable, Sendable {
    case idle
    case recording
    case paused
    case finalizing
}

public struct RecordingConfiguration: Sendable {
    public var appKitRect: CGRect?
    public var displayID: CGDirectDisplayID?
    public var windowID: CGWindowID?
    public var fps: Int
    public var quality: RecordingQuality
    public var showsCursor: Bool
    public var recordSystemAudio: Bool
    public var recordMicrophone: Bool
    public var microphoneDeviceID: String?
    public var excludingWindowIDs: Set<CGWindowID>

    public init(
        appKitRect: CGRect? = nil,
        displayID: CGDirectDisplayID? = nil,
        windowID: CGWindowID? = nil,
        fps: Int = 60,
        quality: RecordingQuality = .high,
        showsCursor: Bool = true,
        recordSystemAudio: Bool = true,
        recordMicrophone: Bool = false,
        microphoneDeviceID: String? = nil,
        excludingWindowIDs: Set<CGWindowID> = []
    ) {
        self.appKitRect = appKitRect
        self.displayID = displayID
        self.windowID = windowID
        self.fps = max(10, min(fps, 60))
        self.quality = quality
        self.showsCursor = showsCursor
        self.recordSystemAudio = recordSystemAudio
        self.recordMicrophone = recordMicrophone
        self.microphoneDeviceID = microphoneDeviceID
        self.excludingWindowIDs = excludingWindowIDs
    }
}

public struct RecordingOutput: Sendable {
    public let videoURL: URL
    public let telemetryURL: URL
    public let telemetry: RecordingTelemetry
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let duration: TimeInterval
}

public enum ScreenRecorderError: Error, LocalizedError {
    case alreadyRecording
    case notRecording
    case setupFailed(String)
    case writerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyRecording: return "当前已有屏幕录制正在进行中。"
        case .notRecording: return "当前没有正在进行的屏幕录制。"
        case .setupFailed(let msg): return "录屏引擎初始化失败：\(msg)"
        case .writerFailed(let msg): return "录屏文件写入失败：\(msg)"
        }
    }
}

/// Real native ScreenCaptureKit + AVAssetWriter (H.264 hardware encoder) recorder with
/// system audio, microphone capture, Pause/Resume PTS adjustment, Restart/Discard, and 60Hz Studio telemetry.
public final class ScreenRecorderEngine: NSObject, @unchecked Sendable {
    public private(set) var state: RecorderState = .idle
    public var onDurationUpdate: ((TimeInterval) -> Void)?

    private let writerQueue = DispatchQueue(label: "com.chengying.recorder.writer")
    private let audioQueue = DispatchQueue(label: "com.chengying.recorder.audio")

    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var micAudioInput: AVAssetWriterInput?
    private var micSession: AVCaptureSession?

    private var outputURL: URL?
    private var telemetryURL: URL?
    private var captureAppKitRect: CGRect = .zero
    private var capturePixelWidth: Int = 0
    private var capturePixelHeight: Int = 0

    private var sessionStarted = false
    private var firstSamplePTS: CMTime = .invalid
    private var lastSamplePTS: CMTime = .invalid
    private var pauseStartPTS: CMTime = .invalid
    private var totalPausedDuration: CMTime = .zero
    private var isPausedInternal = false
    private var lastDurationSent: TimeInterval = 0

    // Telemetry buffers (protected by telemetryLock)
    private let telemetryLock = NSLock()
    private var cursorSamples: [CursorSample] = []
    private var clickEvents: [ClickTelemetryEvent] = []
    private var keystrokeEvents: [KeystrokeTelemetryEvent] = []
    private var telemetryTimer: DispatchSourceTimer?
    private var recordingStartWallTime: TimeInterval = 0
    private var pausedWallAccumulated: TimeInterval = 0
    private var pauseWallBegan: TimeInterval?

    public override init() {
        super.init()
    }

    public func start(config: RecordingConfiguration, outputURL: URL) async throws {
        guard state == .idle else { throw ScreenRecorderError.alreadyRecording }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let displays = await ScreenCaptureService.currentDisplays()
        let primaryHeight = await ScreenCaptureService.primaryDisplayHeight()

        let filter: SCContentFilter
        let streamConfig = SCStreamConfiguration()
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        streamConfig.showsCursor = config.showsCursor
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfig.queueDepth = 6
        streamConfig.capturesAudio = config.recordSystemAudio
        streamConfig.excludesCurrentProcessAudio = true

        if let windowID = config.windowID,
           let scWindow = content.windows.first(where: { $0.windowID == windowID }) {
            filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let appKitRect = CoordinateConverter.cgToAppKit(rect: scWindow.frame, primaryDisplayHeight: primaryHeight)
            let scale = CoordinateConverter.bestDisplay(forAppKitRect: appKitRect, displays: displays)?.scaleFactor ?? 2.0
            captureAppKitRect = appKitRect
            capturePixelWidth = makeEven(max(2, Int(round(scWindow.frame.width * scale))))
            capturePixelHeight = makeEven(max(2, Int(round(scWindow.frame.height * scale))))
            streamConfig.width = capturePixelWidth
            streamConfig.height = capturePixelHeight
        } else {
            let targetRect = config.appKitRect
            let geometry: DisplayGeometry
            if let rect = targetRect, let matched = CoordinateConverter.bestDisplay(forAppKitRect: rect, displays: displays) {
                geometry = matched
            } else if let dID = config.displayID, let matched = displays.first(where: { $0.displayID == dID }) {
                geometry = matched
            } else if let primary = displays.first(where: \.isPrimary) ?? displays.first {
                geometry = primary
            } else {
                throw ScreenRecorderError.setupFailed("No active display found")
            }

            guard let scDisplay = content.displays.first(where: { $0.displayID == geometry.displayID }) ?? content.displays.first else {
                throw ScreenRecorderError.setupFailed("Display not available in ScreenCaptureKit")
            }

            let excluded = content.windows.filter { config.excludingWindowIDs.contains($0.windowID) }
            filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)

            let effectiveAppKit = targetRect.map {
                CoordinateConverter.clamp(rect: $0.standardized, inside: geometry.appKitFrame)
            } ?? geometry.appKitFrame
            let localCG = CoordinateConverter.appKitToDisplayLocalCG(
                rect: effectiveAppKit,
                display: geometry,
                primaryDisplayHeight: primaryHeight
            )

            captureAppKitRect = effectiveAppKit
            let px = CoordinateConverter.pixelSize(for: localCG, scaleFactor: geometry.scaleFactor)
            capturePixelWidth = makeEven(px.width)
            capturePixelHeight = makeEven(px.height)

            streamConfig.sourceRect = localCG
            streamConfig.width = capturePixelWidth
            streamConfig.height = capturePixelHeight
        }

        // Prepare output file and AVAssetWriter
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: capturePixelWidth,
            AVVideoHeightKey: capturePixelHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: config.quality.bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: config.fps,
                AVVideoMaxKeyFrameIntervalKey: config.fps * 2
            ]
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(vInput) else {
            throw ScreenRecorderError.setupFailed("Unable to add H.264 video input to AVAssetWriter")
        }
        writer.add(vInput)

        var sysAudio: AVAssetWriterInput?
        if config.recordSystemAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true
            if writer.canAdd(aInput) {
                writer.add(aInput)
                sysAudio = aInput
            }
        }

        var mAudio: AVAssetWriterInput?
        if config.recordMicrophone {
            let micSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128_000
            ]
            let mInput = AVAssetWriterInput(mediaType: .audio, outputSettings: micSettings)
            mInput.expectsMediaDataInRealTime = true
            if writer.canAdd(mInput) {
                writer.add(mInput)
                mAudio = mInput
            }
        }

        guard writer.startWriting() else {
            throw ScreenRecorderError.writerFailed(writer.error?.localizedDescription ?? "Unknown AVAssetWriter start error")
        }

        // Reset session state
        self.outputURL = outputURL
        self.telemetryURL = outputURL.deletingPathExtension().appendingPathExtension("telemetry.json")
        self.assetWriter = writer
        self.videoInput = vInput
        self.systemAudioInput = sysAudio
        self.micAudioInput = mAudio
        self.sessionStarted = false
        self.firstSamplePTS = .invalid
        self.lastSamplePTS = .invalid
        self.pauseStartPTS = .invalid
        self.totalPausedDuration = .zero
        self.isPausedInternal = false
        self.lastDurationSent = 0

        telemetryLock.withLock {
            cursorSamples.removeAll()
            clickEvents.removeAll()
            keystrokeEvents.removeAll()
            recordingStartWallTime = CACurrentMediaTime()
            pausedWallAccumulated = 0
            pauseWallBegan = nil
        }

        // Setup ScreenCaptureKit stream
        let scStream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: writerQueue)
        if config.recordSystemAudio {
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: writerQueue)
        }
        try await scStream.startCapture()
        self.stream = scStream

        // Optional microphone AVCaptureSession
        if config.recordMicrophone, mAudio != nil {
            startMicrophoneCapture(deviceID: config.microphoneDeviceID)
        }

        startTelemetryTimer()
        state = .recording
    }

    public func pause() {
        guard state == .recording else { return }
        state = .paused
        writerQueue.async { [weak self] in
            guard let self else { return }
            self.isPausedInternal = true
            self.pauseStartPTS = self.lastSamplePTS
        }
        telemetryLock.lock()
        pauseWallBegan = CACurrentMediaTime()
        telemetryLock.unlock()
    }

    public func resume() {
        guard state == .paused else { return }
        state = .recording
        writerQueue.async { [weak self] in
            guard let self else { return }
            self.isPausedInternal = false
        }
        telemetryLock.lock()
        if let began = pauseWallBegan {
            pausedWallAccumulated += max(0, CACurrentMediaTime() - began)
            pauseWallBegan = nil
        }
        telemetryLock.unlock()
    }

    public func recordClickEvent(appKitLocation: CGPoint, isRightClick: Bool) {
        guard state == .recording else { return }
        let norm = normalizedPoint(fromAppKit: appKitLocation)
        let t = currentElapsedWallTime()
        telemetryLock.lock()
        clickEvents.append(ClickTelemetryEvent(timestamp: t, normalizedX: norm.x, normalizedY: norm.y, isRightClick: isRightClick))
        telemetryLock.unlock()
    }

    public func recordKeystrokeEvent(displayText: String, isCommandShortcut: Bool) {
        guard state == .recording else { return }
        let t = currentElapsedWallTime()
        telemetryLock.lock()
        keystrokeEvents.append(KeystrokeTelemetryEvent(timestamp: t, displayText: displayText, isCommandShortcut: isCommandShortcut))
        telemetryLock.unlock()
    }

    public func discard() async {
        stopTelemetryTimer()
        stopMicrophoneCapture()

        if let scStream = stream {
            try? await scStream.stopCapture()
            stream = nil
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writerQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                self.assetWriter?.cancelWriting()
                self.assetWriter = nil
                self.videoInput = nil
                self.systemAudioInput = nil
                self.micAudioInput = nil
                continuation.resume()
            }
        }

        if let url = outputURL {
            try? FileManager.default.removeItem(at: url)
        }
        if let tURL = telemetryURL {
            try? FileManager.default.removeItem(at: tURL)
        }
        state = .idle
    }

    public func stop() async throws -> RecordingOutput {
        guard state == .recording || state == .paused else {
            throw ScreenRecorderError.notRecording
        }
        state = .finalizing
        stopTelemetryTimer()
        stopMicrophoneCapture()

        if let scStream = stream {
            try? await scStream.stopCapture()
            stream = nil
        }

        let finalDuration = currentElapsedWallTime()
        let videoURL = outputURL!
        let telURL = telemetryURL!

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writerQueue.async { [weak self] in
                guard let self, let writer = self.assetWriter else {
                    continuation.resume(throwing: ScreenRecorderError.writerFailed("Missing AVAssetWriter"))
                    return
                }
                self.videoInput?.markAsFinished()
                self.systemAudioInput?.markAsFinished()
                self.micAudioInput?.markAsFinished()

                if writer.status == .writing {
                    writer.finishWriting {
                        if writer.status == .completed {
                            continuation.resume()
                        } else {
                            continuation.resume(throwing: ScreenRecorderError.writerFailed(
                                writer.error?.localizedDescription ?? "Writer finished with status \(writer.status.rawValue)"
                            ))
                        }
                    }
                } else {
                    continuation.resume(throwing: ScreenRecorderError.writerFailed(
                        writer.error?.localizedDescription ?? "Writer not in writing state"
                    ))
                }
            }
        }

        let telemetry = telemetryLock.withLock {
            RecordingTelemetry(
                captureWidth: capturePixelWidth,
                captureHeight: capturePixelHeight,
                duration: max(0.1, finalDuration),
                cursorSamples: cursorSamples,
                clickEvents: clickEvents,
                keystrokeEvents: keystrokeEvents
            )
        }

        if let data = try? JSONEncoder().encode(telemetry) {
            try? data.write(to: telURL, options: .atomic)
        }

        assetWriter = nil
        videoInput = nil
        systemAudioInput = nil
        micAudioInput = nil
        state = .idle

        return RecordingOutput(
            videoURL: videoURL,
            telemetryURL: telURL,
            telemetry: telemetry,
            pixelWidth: capturePixelWidth,
            pixelHeight: capturePixelHeight,
            duration: telemetry.duration
        )
    }

    // MARK: - Telemetry & Microphone Helpers

    private func startTelemetryTimer() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(16)) // ~60Hz
        timer.setEventHandler { [weak self] in
            guard let self, self.state == .recording else { return }
            let loc = NSEvent.mouseLocation
            let pressed = NSEvent.pressedMouseButtons != 0
            let norm = self.normalizedPoint(fromAppKit: loc)
            let t = self.currentElapsedWallTime()
            self.telemetryLock.lock()
            self.cursorSamples.append(CursorSample(timestamp: t, normalizedX: norm.x, normalizedY: norm.y, isPressed: pressed))
            self.telemetryLock.unlock()

            if t - self.lastDurationSent >= 0.2 {
                self.lastDurationSent = t
                DispatchQueue.main.async {
                    self.onDurationUpdate?(t)
                }
            }
        }
        timer.resume()
        telemetryTimer = timer
    }

    private func stopTelemetryTimer() {
        telemetryTimer?.cancel()
        telemetryTimer = nil
    }

    private func currentElapsedWallTime() -> TimeInterval {
        telemetryLock.lock()
        defer { telemetryLock.unlock() }
        let now = pauseWallBegan ?? CACurrentMediaTime()
        return max(0, now - recordingStartWallTime - pausedWallAccumulated)
    }

    private func normalizedPoint(fromAppKit point: CGPoint) -> CGPoint {
        guard captureAppKitRect.width > 0, captureAppKitRect.height > 0 else {
            return CGPoint(x: 0.5, y: 0.5)
        }
        let nx = (point.x - captureAppKitRect.minX) / captureAppKitRect.width
        // Invert Y: AppKit bottom-left -> top-left normalized [0, 1]
        let ny = 1.0 - ((point.y - captureAppKitRect.minY) / captureAppKitRect.height)
        return CGPoint(x: min(max(nx, 0), 1), y: min(max(ny, 0), 1))
    }

    private func startMicrophoneCapture(deviceID: String?) {
        let session = AVCaptureSession()
        let device: AVCaptureDevice?
        if let deviceID, let chosen = AVCaptureDevice(uniqueID: deviceID) {
            device = chosen
        } else {
            device = AVCaptureDevice.default(for: .audio)
        }
        guard let mic = device, let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) else {
            return
        }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: audioQueue)
        if session.canAddOutput(output) {
            session.addOutput(output)
        }
        session.startRunning()
        micSession = session
    }

    private func stopMicrophoneCapture() {
        micSession?.stopRunning()
        micSession = nil
    }

    private func makeEven(_ value: Int) -> Int {
        value % 2 == 0 ? value : value + 1
    }

    private func adjustSampleBuffer(_ sampleBuffer: CMSampleBuffer, offset: CMTime) -> CMSampleBuffer? {
        guard offset != .zero else { return sampleBuffer }
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return sampleBuffer }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count)
        for i in 0..<timings.count {
            if timings[i].presentationTimeStamp.isValid {
                timings[i].presentationTimeStamp = CMTimeSubtract(timings[i].presentationTimeStamp, offset)
            }
            if timings[i].decodeTimeStamp.isValid {
                timings[i].decodeTimeStamp = CMTimeSubtract(timings[i].decodeTimeStamp, offset)
            }
        }
        var adjusted: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: timings.count,
            sampleTimingArray: &timings,
            sampleBufferOut: &adjusted
        )
        return adjusted
    }
}

// MARK: - SCStreamOutput & SCStreamDelegate

extension ScreenRecorderEngine: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer), !isPausedInternal else { return }
        guard let writer = assetWriter, writer.status == .writing else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid else { return }

        if type == .screen {
            // Strictly check SCStreamFrameInfo.status == .complete to avoid idle/blank buffers crashing AVAssetWriter
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
               let first = attachments.first,
               let statusRaw = first[.status] as? Int,
               let frameStatus = SCFrameStatus(rawValue: statusRaw),
               frameStatus != .complete {
                return
            }

            if pauseStartPTS.isValid {
                let delta = CMTimeSubtract(pts, pauseStartPTS)
                if delta.seconds > 0 {
                    totalPausedDuration = CMTimeAdd(totalPausedDuration, delta)
                }
                pauseStartPTS = .invalid
            }
            lastSamplePTS = pts

            let adjustedPTS = CMTimeSubtract(pts, totalPausedDuration)
            if !sessionStarted {
                firstSamplePTS = adjustedPTS
                writer.startSession(atSourceTime: adjustedPTS)
                sessionStarted = true
            }

            guard let vInput = videoInput, vInput.isReadyForMoreMediaData else { return }
            if let toAppend = adjustSampleBuffer(sampleBuffer, offset: totalPausedDuration) {
                vInput.append(toAppend)
            }
        } else if type == .audio {
            guard sessionStarted, let aInput = systemAudioInput, aInput.isReadyForMoreMediaData else { return }
            if let toAppend = adjustSampleBuffer(sampleBuffer, offset: totalPausedDuration) {
                aInput.append(toAppend)
            }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        if state == .recording || state == .paused {
            state = .idle
        }
    }
}

// MARK: - AVCaptureAudioDataOutputSampleBufferDelegate (Microphone)

extension ScreenRecorderEngine: AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        writerQueue.async { [weak self] in
            guard let self, self.sessionStarted, !self.isPausedInternal,
                  let writer = self.assetWriter, writer.status == .writing,
                  let mInput = self.micAudioInput, mInput.isReadyForMoreMediaData else {
                return
            }
            if let toAppend = self.adjustSampleBuffer(sampleBuffer, offset: self.totalPausedDuration) {
                mInput.append(toAppend)
            }
        }
    }
}

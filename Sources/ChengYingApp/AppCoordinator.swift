import AppKit
import AVFoundation
import ChengYingCore
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

/// Central native macOS orchestrator wiring together:
/// Menu Bar, Global Hotkeys, URL Schemes, Screen Capture, Scrolling Capture, OCR/QR, Self-Timer,
/// Floating Preview Overlay, Annotation Editor, Pin Screenshots, Screen Recording + HUDs + Webcam + Clicks + Keystrokes,
/// Video Editor, Capture History, Desktop Icons Manager, Cloud Share Server, and 9-Tab Settings.
@MainActor
public final class AppCoordinator {
    public let settingsStore: SettingsStore
    public let historyStore: CaptureHistoryStore
    public let cloudService: CloudShareService
    public let captureService: ScreenCaptureService
    public let desktopIconsManager: DesktopIconsManager
    public let recorderEngine: ScreenRecorderEngine

    private let desktopCoverManager = DesktopCoverOverlayManager()
    private let hotkeyManager = HotkeyManager()
    private let permissionsController = PermissionsWindowController()
    private let allInOneOverlay = AllInOneOverlayController()
    private let selfTimerHUD = SelfTimerHUDController()
    private let scrollingController: ScrollingCaptureController
    private let annotationManager = AnnotationEditorWindowManager()
    private let pinnedManager = PinnedScreenshotManager()
    private let recordingHUD = RecordingHUDController()
    private let webcamOverlay = WebcamOverlayController()
    private let clickHighlight = ClickHighlightController()
    private let keystrokeHUD = KeystrokeHUDController()
    private let studioManager = StudioEditorWindowManager()
    private let historyWindow = CaptureHistoryWindowController()
    private let settingsWindow = SettingsWindowController()
    private var quickAccess: QuickAccessOverlayManager!
    private var menuBar: MenuBarController?
    private var toastPanel: NonActivatingPanel?
    private var memoryPressureMonitor: MemoryPressureMonitor?

    public private(set) var isRecording = false
    public private(set) var isRecordingPaused = false
    private var lastRecordingConfig: RecordingConfiguration?
    private var activeRecordingTempURL: URL?

    public var isDesktopIconsHidden: Bool { desktopIconsManager.isHidden }
    public var hasRecentlyClosedOverlay: Bool { quickAccess.hasRecentlyClosed }
    public var areOverlaysHidden: Bool { quickAccess.areOverlaysTemporarilyHidden }
    public var hasLockedPinnedWindows: Bool { pinnedManager.hasLockedWindows }

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        historyStore: CaptureHistoryStore = CaptureHistoryStore(),
        cloudService: CloudShareService = CloudShareService()
    ) {
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.cloudService = cloudService
        self.captureService = ScreenCaptureService()
        self.desktopIconsManager = DesktopIconsManager()
        self.recorderEngine = ScreenRecorderEngine()
        self.scrollingController = ScrollingCaptureController(captureService: captureService)

        setupSubsystems()
    }

    private func setupSubsystems() {
        // 1. Desktop Icons instant overlay hook
        desktopIconsManager.onOverlayVisibilityChanged = { [weak self] visible in
            Task { @MainActor [weak self] in
                self?.desktopCoverManager.setVisible(visible)
                self?.menuBar?.rebuildMenu()
            }
        }

        // 2. Floating Preview Overlay Manager
        quickAccess = QuickAccessOverlayManager(
            settingsStore: settingsStore,
            callbacks: QuickAccessCallbacks(
                onCopy: { [weak self] item in self?.copyCaptureItem(item) },
                onSave: { [weak self] item in self?.saveCaptureItemToExportFolder(item) },
                onAnnotate: { [weak self] item in self?.openEditorForItem(item) },
                onPin: { [weak self] item in self?.pinCaptureItem(item) },
                onOCR: { [weak self] item in self?.runOCROnItem(item) },
                onCloudUpload: { [weak self] item in self?.uploadItemToCloud(item) },
                onDismiss: { [weak self] _ in self?.menuBar?.rebuildMenu() }
            )
        )

        // 3. Pinned Screenshot callbacks
        pinnedManager.onAnnotatePinned = { [weak self] cg, title in
            self?.openAnnotationEditor(image: cg, title: title)
        }
        pinnedManager.onOCRPinned = { [weak self] cg in
            Task { await self?.performOCR(on: cg) }
        }
        pinnedManager.onSavePinned = { [weak self] cg, title in
            self?.saveCGImageWithPanel(cg, suggestedName: title)
        }
        pinnedManager.onToast = { [weak self] msg in
            self?.showToast(msg)
        }
        pinnedManager.onStateChanged = { [weak self] in
            self?.menuBar?.rebuildMenu()
        }

        // 4. Recording Engine callbacks
        recorderEngine.onDurationUpdate = { [weak self] elapsed in
            guard let self, self.isRecording else { return }
            self.recordingHUD.update(elapsed: elapsed, isPaused: self.isRecordingPaused)
            self.menuBar?.updateRecordingIndicator(duration: elapsed, isPaused: self.isRecordingPaused)
        }

        clickHighlight.onClickCaptured = { [weak self] location, isRight in
            self?.recorderEngine.recordClickEvent(appKitLocation: location, isRightClick: isRight)
        }
        keystrokeHUD.onKeystrokeCaptured = { [weak self] text, isCmd in
            self?.recorderEngine.recordKeystrokeEvent(displayText: text, isCommandShortcut: isCmd)
        }

        // 5. Global Carbon Hotkeys
        hotkeyManager.onActionTriggered = { [weak self] action in
            self?.handleShortcutAction(action)
        }
        hotkeyManager.registerAll(from: settingsStore.settings.shortcuts)

        // 6. Prune expired Capture History on launch
        historyStore.pruneExpired(retention: settingsStore.settings.historyRetention)

        // 7. System memory pressure auto-purge (keeps long-running menu bar footprint ultra-lean)
        memoryPressureMonitor = MemoryPressureMonitor {
            RenderMemoryPool.purgeCaches()
            BoundedThumbnailCache.shared.purge()
        }
    }

    public func startUI() {
        applyDockVisibility(settingsStore.settings.showInDock)
        menuBar = MenuBarController(coordinator: self)

        // Start built-in Local Share Server quietly if selected
        if settingsStore.settings.cloudProvider == .localShareServer {
            Task {
                _ = try? await cloudService.startLocalServer(port: settingsStore.settings.cloudServerPort)
            }
        }
    }

    public func applyDockVisibility(_ showInDock: Bool) {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    // MARK: - Shortcut & URL Scheme Dispatch

    public func handleShortcutAction(_ action: ShortcutAction) {
        switch action {
        case .allInOne: startAllInOne(initialMode: .area)
        case .captureArea: startAllInOne(initialMode: .area)
        case .capturePreviousArea: capturePreviousArea()
        case .captureFullscreen: captureFullscreen()
        case .captureWindow: startAllInOne(initialMode: .window)
        case .scrollingCapture: startAllInOne(initialMode: .scrolling)
        case .captureTextOCR: startAllInOne(initialMode: .ocr)
        case .selfTimer: startSelfTimer(seconds: settingsStore.settings.selfTimerSeconds)
        case .recordScreen: startAllInOne(initialMode: .record)
        case .pinFromClipboard: pinFromClipboard()
        case .openHistory: showHistory()
        case .toggleDesktopIcons: toggleDesktopIcons()
        case .restoreRecentlyClosed: restoreRecentlyClosedOverlay()
        case .toggleHideOverlays: toggleTemporarilyHideOverlays()
        case .unlockAllPinned: unlockAllPinned()
        }
    }

    public func handleURLAction(_ action: ChengYingURLAction) {
        switch action {
        case .allInOne: startAllInOne(initialMode: .area)
        case .captureArea: startAllInOne(initialMode: .area)
        case .capturePreviousArea: capturePreviousArea()
        case .captureFullscreen: captureFullscreen()
        case .captureWindow: startAllInOne(initialMode: .window)
        case .scrollingCapture: startAllInOne(initialMode: .scrolling)
        case .captureText: startAllInOne(initialMode: .ocr)
        case .selfTimer(let sec): startSelfTimer(seconds: sec ?? settingsStore.settings.selfTimerSeconds)
        case .recordScreen: startAllInOne(initialMode: .record)
        case .openAnnotate(let path):
            if let path { openFile(URL(fileURLWithPath: path)) } else { openAnnotateFromFileDialog() }
        case .openVideoEditor(let path):
            if let path { openStudioEditor(videoURL: URL(fileURLWithPath: path)) } else { openStudioFromFileDialog() }
        case .openHistory: showHistory()
        case .pin(let path):
            if let path, let cg = ImageExporter.loadCGImage(from: URL(fileURLWithPath: path)) {
                pinnedManager.pin(image: cg, title: URL(fileURLWithPath: path).lastPathComponent)
            } else {
                pinFromClipboard()
            }
        case .toggleDesktopIcons: toggleDesktopIcons()
        case .hideDesktopIcons:
            desktopIconsManager.setHidden(true, method: settingsStore.settings.desktopIconHideMethod)
            menuBar?.rebuildMenu()
        case .showDesktopIcons:
            desktopIconsManager.setHidden(false, method: settingsStore.settings.desktopIconHideMethod)
            menuBar?.rebuildMenu()
        case .restoreRecentlyClosed: restoreRecentlyClosedOverlay()
        case .openSettings: showSettings()
        }
    }

    public func openFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == ChengYingProject.fileExtension {
            if let proj = try? ImageExporter.loadProject(from: url),
               let cg = ImageExporter.loadCGImage(from: proj.baseImagePNGData) {
                openAnnotationEditor(image: cg, title: proj.title, project: proj)
            }
            return
        }
        if ["mp4", "mov", "m4v"].contains(ext) {
            openStudioEditor(videoURL: url)
            return
        }
        if let cg = ImageExporter.loadCGImage(from: url) {
            openAnnotationEditor(image: cg, title: url.deletingPathExtension().lastPathComponent)
        }
    }

    // MARK: - Capture Flows

    public func startAllInOne(initialMode: CaptureMode) {
        guard ensureScreenPermissionOrPrompt() else { return }
        allInOneOverlay.present(
            initialMode: initialMode,
            settings: settingsStore.settings,
            captureService: captureService
        ) { [weak self] result in
            self?.handleOverlaySelection(result)
        }
    }

    private func handleOverlaySelection(_ result: OverlaySelectionResult) {
        switch result {
        case .cancelled:
            break

        case .colorPicked(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            SoundEffectPlayer.playCopy(enabled: settingsStore.settings.playSounds)
            showToast("已复制色值：\(text)")

        case .directCopy(let image, let appKitRect, let displayID):
            settingsStore.settings.lastSelection = LastSelectionRecord(appKitRect: appKitRect, displayID: displayID)
            menuBar?.rebuildMenu()
            recordScreenshotInHistory(image)
            ImageExporter.copyToPasteboard(image: image)
            SoundEffectPlayer.playCopy(enabled: settingsStore.settings.playSounds)
            if settingsStore.settings.autoSaveAfterCapture {
                saveCGImageToExportFolder(image)
            }
            showToast("已复制到剪贴板")

        case .directPin(let image, let appKitRect, let displayID):
            settingsStore.settings.lastSelection = LastSelectionRecord(appKitRect: appKitRect, displayID: displayID)
            menuBar?.rebuildMenu()
            let title = recordScreenshotInHistory(image)?.title ?? "澄影贴图"
            SoundEffectPlayer.playShutter(enabled: settingsStore.settings.playSounds)
            pinnedManager.pin(image: image, title: title, atAppKitRect: appKitRect)

        case .directSave(let image, let appKitRect, let displayID):
            settingsStore.settings.lastSelection = LastSelectionRecord(appKitRect: appKitRect, displayID: displayID)
            menuBar?.rebuildMenu()
            recordScreenshotInHistory(image)
            SoundEffectPlayer.playShutter(enabled: settingsStore.settings.playSounds)
            saveCGImageToExportFolder(image)

        case .directAnnotate(let baseImage, let layers, let appKitRect, let displayID):
            settingsStore.settings.lastSelection = LastSelectionRecord(appKitRect: appKitRect, displayID: displayID)
            menuBar?.rebuildMenu()
            let title = settingsStore.settings.formattedFilename(ext: "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let project: ChengYingProject? = ImageExporter.pngData(from: baseImage).map { png in
                ChengYingProject(title: title, baseImagePNGData: png, layers: layers)
            }
            openAnnotationEditor(image: baseImage, title: title, project: project)

        case .directOCR(let image):
            SoundEffectPlayer.playShutter(enabled: settingsStore.settings.playSounds)
            Task { await performOCR(on: image) }

        case .fullscreen(let displayID):
            captureFullscreen(displayID: displayID)

        case .window(let win, let style, let includeShadow):
            Task {
                await captureWindow(windowInfo: win, style: style, includeShadow: includeShadow)
            }

        case .area(let appKitRect, let displayID, let frozenImage, let mode):
            settingsStore.settings.lastSelection = LastSelectionRecord(appKitRect: appKitRect, displayID: displayID)
            menuBar?.rebuildMenu()

            switch mode {
            case .area:
                Task { await captureArea(appKitRect: appKitRect, frozenBackdrop: frozenImage, displayID: displayID) }
            case .ocr:
                Task { await captureOCR(appKitRect: appKitRect) }
            case .scrolling:
                scrollingController.begin(
                    appKitRect: appKitRect,
                    onComplete: { [weak self] stitched in
                        self?.deliverCapturedScreenshot(stitched, titlePrefix: "澄影长截图")
                    },
                    onCancel: {}
                )
            case .selfTimer:
                startSelfTimer(seconds: settingsStore.settings.selfTimerSeconds, targetArea: appKitRect)
            case .record:
                startRecording(appKitRect: appKitRect, displayID: displayID)
            case .fullscreen:
                captureFullscreen(displayID: displayID)
            case .window:
                break
            }
        }
    }

    @discardableResult
    private func recordScreenshotInHistory(_ image: CGImage, titlePrefix: String? = nil) -> CaptureItem? {
        let settings = settingsStore.settings
        let title = titlePrefix ?? settings.formattedFilename(ext: "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let project = settings.autoSaveChengYingProjects
            ? ImageExporter.pngData(from: image).map { ChengYingProject(title: title, baseImagePNGData: $0) }
            : nil
        return try? historyStore.addScreenshot(
            image: image,
            title: title,
            format: settings.imageFormat,
            quality: settings.jpegQuality,
            project: project
        )
    }

    private func saveCGImageToExportFolder(_ image: CGImage) {
        let settings = settingsStore.settings
        let dir = URL(fileURLWithPath: settings.exportDirectoryPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let filename = settings.formattedFilename(ext: settings.imageFormat.fileExtension)
        let dest = dir.appendingPathComponent(filename)
        do {
            try ImageExporter.write(image: image, to: dest, format: settings.imageFormat, quality: settings.jpegQuality)
            showToast("已保存到 \(dir.lastPathComponent)/\(filename)")
        } catch {
            showToast("保存失败：\(error.localizedDescription)")
        }
    }

    private func saveCGImageWithPanel(_ image: CGImage, suggestedName: String) {
        let settings = settingsStore.settings
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(suggestedName).\(settings.imageFormat.fileExtension)"
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        if panel.runModal() == .OK, let url = panel.url {
            let ext = url.pathExtension.lowercased()
            let fmt: ImageExportFormat
            switch ext {
            case "jpg", "jpeg": fmt = .jpeg
            case "tiff", "tif": fmt = .tiff
            case "heic": fmt = .heic
            default: fmt = .png
            }
            do {
                try ImageExporter.write(image: image, to: url, format: fmt, quality: settings.jpegQuality)
                showToast("已保存：\(url.lastPathComponent)")
            } catch {
                showToast("保存失败：\(error.localizedDescription)")
            }
        }
    }

    public func captureFullscreen(displayID: CGDirectDisplayID? = nil) {
        guard ensureScreenPermissionOrPrompt() else { return }
        let settings = settingsStore.settings
        if settings.autoHideDesktopIconsForScreenshots {
            desktopIconsManager.beginTemporaryHide(method: settings.desktopIconHideMethod)
        }
        Task {
            defer {
                if settings.autoHideDesktopIconsForScreenshots {
                    desktopIconsManager.endTemporaryHide()
                }
            }
            if settings.autoHideDesktopIconsForScreenshots {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            let excluded = OverlayWindowRegistry.shared.excludedWindowIDs
            do {
                let image = try await captureService.captureFullscreen(
                    displayID: displayID,
                    excludingWindowIDs: excluded,
                    showsCursor: settings.showCursorInScreenshots,
                    retina2x: settings.retinaScale2x
                )
                deliverCapturedScreenshot(image)
            } catch {
                showToast("全屏截图失败：\(error.localizedDescription)")
            }
        }
    }

    public func capturePreviousArea() {
        guard ensureScreenPermissionOrPrompt() else { return }
        guard let last = settingsStore.settings.lastSelection else {
            showToast("暂无已保存的上次选区")
            return
        }
        Task {
            await captureArea(appKitRect: last.appKitRect, frozenBackdrop: nil, displayID: last.displayID)
        }
    }

    private func captureArea(appKitRect: CGRect, frozenBackdrop: CGImage?, displayID: UInt32) async {
        let settings = settingsStore.settings
        if let frozenBackdrop,
           let display = ScreenCaptureService.currentDisplays().first(where: { $0.displayID == displayID }) {
            let primaryH = ScreenCaptureService.primaryDisplayHeight()
            let localCG = CoordinateConverter.appKitToDisplayLocalCG(rect: appKitRect, display: display, primaryDisplayHeight: primaryH)
            let scale = CGFloat(frozenBackdrop.width) / max(display.appKitFrame.width, 1)
            let pxRect = CGRect(
                x: localCG.minX * scale,
                y: localCG.minY * scale,
                width: localCG.width * scale,
                height: localCG.height * scale
            ).integral
            if let cropped = frozenBackdrop.cropping(to: pxRect) {
                deliverCapturedScreenshot(cropped)
                return
            }
        }

        if settings.autoHideDesktopIconsForScreenshots {
            desktopIconsManager.beginTemporaryHide(method: settings.desktopIconHideMethod)
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        defer {
            if settings.autoHideDesktopIconsForScreenshots {
                desktopIconsManager.endTemporaryHide()
            }
        }

        let excluded = OverlayWindowRegistry.shared.excludedWindowIDs
        do {
            let image = try await captureService.captureArea(
                appKitRect: appKitRect,
                excludingWindowIDs: excluded,
                showsCursor: settings.showCursorInScreenshots,
                retina2x: settings.retinaScale2x
            )
            deliverCapturedScreenshot(image)
        } catch {
            showToast("区域截图失败：\(error.localizedDescription)")
        }
    }

    private func captureWindow(windowInfo: CapturableWindowInfo, style: WindowCaptureStyle, includeShadow: Bool) async {
        let settings = settingsStore.settings
        do {
            var bg = settings.defaultBackground
            bg.padding = settings.windowCapturePadding
            let image = try await captureService.captureWindow(
                windowID: windowInfo.windowID,
                style: style,
                includeShadow: includeShadow,
                backgroundConfig: style == .withBackground ? bg : nil,
                showsCursor: settings.showCursorInScreenshots,
                retina2x: settings.retinaScale2x
            )
            deliverCapturedScreenshot(image, titlePrefix: windowInfo.appName)
        } catch {
            showToast("窗口截图失败：\(error.localizedDescription)")
        }
    }

    public func startSelfTimer(seconds: Int, targetArea: CGRect? = nil) {
        guard ensureScreenPermissionOrPrompt() else { return }
        selfTimerHUD.start(
            seconds: seconds,
            playSound: settingsStore.settings.playSounds,
            onComplete: { [weak self] in
                guard let self else { return }
                if let area = targetArea {
                    Task { await self.captureArea(appKitRect: area, frozenBackdrop: nil, displayID: CGMainDisplayID()) }
                } else {
                    self.captureFullscreen()
                }
            },
            onCancel: {}
        )
    }

    private func captureOCR(appKitRect: CGRect) async {
        let excluded = OverlayWindowRegistry.shared.excludedWindowIDs
        do {
            let image = try await captureService.captureArea(
                appKitRect: appKitRect,
                excludingWindowIDs: excluded,
                showsCursor: false,
                retina2x: true
            )
            SoundEffectPlayer.playShutter(enabled: settingsStore.settings.playSounds)
            await performOCR(on: image)
        } catch {
            showToast("OCR 截图失败：\(error.localizedDescription)")
        }
    }

    private func performOCR(on image: CGImage, updateHistoryItemID: UUID? = nil) async {
        do {
            // Runs in isolated short-lived --ocr-worker subprocess so Vision's 200-350MB weights
            // are 100% reclaimed by macOS immediately after recognition completes.
            let result = try await OCREngine.recognizeIsolated(
                in: image,
                workerExecutableURL: Bundle.main.executableURL,
                languages: settingsStore.settings.ocrLanguages
            )
            if result.isEmpty {
                showToast("未识别到文字或二维码")
                return
            }
            let text = settingsStore.settings.ocrPreserveLineBreaks
                ? (result.fullTextWithLineBreaks.isEmpty ? result.bestClipboardText : result.fullTextWithLineBreaks)
                : (result.fullTextJoined.isEmpty ? result.bestClipboardText : result.fullTextJoined)

            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            SoundEffectPlayer.playCopy(enabled: settingsStore.settings.playSounds)

            if let id = updateHistoryItemID {
                historyStore.updateOCRText(for: id, text: text)
            }

            let preview = text.replacingOccurrences(of: "\n", with: " ").prefix(48)
            if !result.qrPayloads.isEmpty {
                showToast("已复制二维码：\(preview)")
            } else {
                showToast("已复制文字：\(preview)")
            }
        } catch {
            showToast("文字识别失败：\(error.localizedDescription)")
        }
    }

    private func deliverCapturedScreenshot(_ image: CGImage, titlePrefix: String? = nil) {
        let settings = settingsStore.settings
        SoundEffectPlayer.playShutter(enabled: settings.playSounds)

        let title = titlePrefix ?? settings.formattedFilename(ext: "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let project = settings.autoSaveChengYingProjects
            ? ImageExporter.pngData(from: image).map { ChengYingProject(title: title, baseImagePNGData: $0) }
            : nil

        guard let item = try? historyStore.addScreenshot(
            image: image,
            title: title,
            format: settings.imageFormat,
            quality: settings.jpegQuality,
            project: project
        ) else {
            return
        }

        // Optional background OCR indexing for history search (OFF by default to keep idle RAM minimal;
        // when enabled, runs in isolated --ocr-worker subprocess so weights never stay resident).
        if settings.ocrAutoIndexHistoryInBackground {
            let langs = settings.ocrLanguages
            let exeURL = Bundle.main.executableURL
            Task {
                if let ocr = try? await OCREngine.recognizeIsolated(in: image, workerExecutableURL: exeURL, languages: langs), !ocr.isEmpty {
                    await MainActor.run {
                        self.historyStore.updateOCRText(for: item.id, text: ocr.bestClipboardText)
                    }
                }
            }
        }

        if settings.autoCopyAfterCapture {
            ImageExporter.copyToPasteboard(image: image)
        }
        if settings.autoSaveAfterCapture {
            saveCaptureItemToExportFolder(item)
        }
        if settings.showQuickAccessAfterCapture {
            quickAccess.present(item: item)
        }
        menuBar?.rebuildMenu()
    }

    // MARK: - Screen Recording Flows

    public func startRecording(appKitRect: CGRect? = nil, displayID: CGDirectDisplayID? = nil, windowID: CGWindowID? = nil) {
        guard ensureScreenPermissionOrPrompt(), !isRecording else { return }
        let settings = settingsStore.settings

        if settings.autoHideDesktopIconsForRecording {
            desktopIconsManager.beginTemporaryHide(method: settings.desktopIconHideMethod)
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChengYing-Rec-\(UUID().uuidString).mp4")
        activeRecordingTempURL = tempURL

        // Show live Recording HUD & optional Webcam / Clicks / Keystrokes BEFORE starting stream
        recordingHUD.show(
            onStop: { [weak self] in self?.stopRecording() },
            onTogglePause: { [weak self] in self?.togglePauseRecording() },
            onRestart: { [weak self] in self?.restartRecording() },
            onDiscard: { [weak self] in self?.discardRecording() }
        )

        if settings.recordCamera {
            webcamOverlay.show(
                deviceID: settings.cameraDeviceID,
                shape: settings.webcamShape,
                position: settings.webcamPosition
            )
        }

        clickHighlight.start(
            showVisualHighlight: settings.highlightClicks,
            color: settings.clickHighlightColor,
            size: settings.clickHighlightSize,
            style: settings.clickHighlightStyle,
            animated: settings.clickHighlightAnimated
        )

        keystrokeHUD.start(
            showVisualHUD: settings.showKeystrokes,
            position: settings.keystrokePosition,
            style: settings.keystrokeStyle,
            scale: settings.keystrokeScale,
            onlyCommandKeys: settings.keystrokeOnlyCommandKeys
        )

        let config = RecordingConfiguration(
            appKitRect: appKitRect,
            displayID: displayID,
            windowID: windowID,
            fps: settings.recordingFPS,
            quality: settings.recordingQuality,
            showsCursor: settings.showCursorInRecording,
            recordSystemAudio: settings.recordSystemAudio,
            recordMicrophone: settings.recordMicrophone,
            microphoneDeviceID: settings.microphoneDeviceID,
            excludingWindowIDs: OverlayWindowRegistry.shared.excludedWindowIDs
        )
        lastRecordingConfig = config

        Task {
            do {
                try await recorderEngine.start(config: config, outputURL: tempURL)
                isRecording = true
                isRecordingPaused = false
                SoundEffectPlayer.playRecordingStart(enabled: settings.playSounds)
                menuBar?.updateRecordingIndicator(duration: 0, isPaused: false)
                menuBar?.rebuildMenu()
            } catch {
                stopRecordingOverlays()
                if settings.autoHideDesktopIconsForRecording {
                    desktopIconsManager.endTemporaryHide()
                }
                showToast("录屏启动失败：\(error.localizedDescription)")
            }
        }
    }

    public func togglePauseRecording() {
        guard isRecording else { return }
        if isRecordingPaused {
            recorderEngine.resume()
            isRecordingPaused = false
        } else {
            recorderEngine.pause()
            isRecordingPaused = true
        }
        menuBar?.rebuildMenu()
    }

    public func restartRecording() {
        guard isRecording, let cfg = lastRecordingConfig else { return }
        Task {
            await recorderEngine.discard()
            isRecording = false
            isRecordingPaused = false
            stopRecordingOverlays()
            startRecording(appKitRect: cfg.appKitRect, displayID: cfg.displayID, windowID: cfg.windowID)
        }
    }

    public func discardRecording() {
        guard isRecording else { return }
        Task {
            await recorderEngine.discard()
            finishRecordingCleanup()
            showToast("已丢弃本次录制")
        }
    }

    public func stopRecording() {
        guard isRecording else { return }
        let settings = settingsStore.settings
        Task {
            do {
                let output = try await recorderEngine.stop()
                finishRecordingCleanup()
                SoundEffectPlayer.playRecordingStop(enabled: settings.playSounds)

                if settings.recordingFormat == .gif {
                    showToast("正在将录屏转换为 GIF...")
                    let gifURL = output.videoURL.deletingPathExtension().appendingPathExtension("gif")
                    try await GIFExporter.exportGIF(
                        fromVideoURL: output.videoURL,
                        to: gifURL,
                        options: GIFExportOptions(fps: settings.gifFPS, maxWidth: settings.gifMaxWidth)
                    )
                    if let item = try? historyStore.addMedia(
                        kind: .gif,
                        sourceFileURL: gifURL,
                        pixelWidth: output.pixelWidth,
                        pixelHeight: output.pixelHeight,
                        duration: output.duration
                    ) {
                        quickAccess.present(item: item)
                    }
                    showToast("GIF 已生成")
                } else {
                    if let item = try? historyStore.addMedia(
                        kind: .video,
                        sourceFileURL: output.videoURL,
                        pixelWidth: output.pixelWidth,
                        pixelHeight: output.pixelHeight,
                        duration: output.duration,
                        telemetryURL: output.telemetryURL
                    ) {
                        if settings.showQuickAccessAfterCapture {
                            quickAccess.present(item: item)
                        }
                        if settings.autoOpenStudioAfterRecording {
                            openStudioEditor(for: item)
                        }
                    }
                }
            } catch {
                finishRecordingCleanup()
                showToast("停止录制出错：\(error.localizedDescription)")
            }
        }
    }

    private func stopRecordingOverlays() {
        recordingHUD.hide()
        webcamOverlay.hide()
        clickHighlight.stop()
        keystrokeHUD.stop()
    }

    private func finishRecordingCleanup() {
        isRecording = false
        isRecordingPaused = false
        stopRecordingOverlays()
        if settingsStore.settings.autoHideDesktopIconsForRecording {
            desktopIconsManager.endTemporaryHide()
        }
        menuBar?.configureIdleIcon()
        menuBar?.rebuildMenu()
    }

    // MARK: - Actions on Capture Items (Copy, Save, Annotate, Studio, Pin, OCR, Cloud)

    public func copyCaptureItem(_ item: CaptureItem) {
        if item.kind == .screenshot, let cg = ImageExporter.loadCGImage(from: item.fileURL) {
            ImageExporter.copyToPasteboard(image: cg)
        } else {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([item.fileURL as NSURL])
        }
        SoundEffectPlayer.playCopy(enabled: settingsStore.settings.playSounds)
    }

    public func saveCaptureItemToExportFolder(_ item: CaptureItem) {
        let dir = URL(fileURLWithPath: settingsStore.settings.exportDirectoryPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = item.fileURL.pathExtension.isEmpty ? "png" : item.fileURL.pathExtension
        let filename = settingsStore.settings.formattedFilename(ext: ext)
        let dest = dir.appendingPathComponent(filename)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: item.fileURL, to: dest)
            showToast("已保存到 \(dir.lastPathComponent)/\(filename)")
        } catch {
            showToast("保存失败：\(error.localizedDescription)")
        }
    }

    public func openEditorForItem(_ item: CaptureItem) {
        if item.kind == .video {
            openStudioEditor(for: item)
            return
        }
        if let projURL = item.projectURL,
           let proj = try? ImageExporter.loadProject(from: projURL),
           let cg = ImageExporter.loadCGImage(from: proj.baseImagePNGData) {
            openAnnotationEditor(image: cg, title: item.title, project: proj, existingItemID: item.id)
        } else if let cg = ImageExporter.loadCGImage(from: item.fileURL) {
            openAnnotationEditor(image: cg, title: item.title, existingItemID: item.id)
        }
    }

    public func openAnnotationEditor(
        image: CGImage,
        title: String,
        project: ChengYingProject? = nil,
        existingItemID: UUID? = nil
    ) {
        annotationManager.openEditor(
            baseImage: image,
            title: title,
            project: project,
            existingItemID: existingItemID,
            settingsStore: settingsStore,
            callbacks: AnnotationEditorCallbacks(
                onSaveCompleted: { [weak self] renderedCG, proj, _ in
                    guard let self else { return }
                    if let updated = try? self.historyStore.addScreenshot(
                        image: renderedCG,
                        title: proj?.title ?? title,
                        format: self.settingsStore.settings.imageFormat,
                        quality: self.settingsStore.settings.jpegQuality,
                        project: proj
                    ) {
                        self.quickAccess.present(item: updated)
                    }
                },
                onPinImage: { [weak self] cg, t in self?.pinnedManager.pin(image: cg, title: t) },
                onOCRImage: { [weak self] cg in
                    Task { await self?.performOCR(on: cg) }
                },
                onCloudUploadImage: { [weak self] cg, t in
                    self?.uploadCGImageToCloud(cg, title: t)
                }
            )
        )
    }

    public func openStudioEditor(for item: CaptureItem) {
        var telemetry: RecordingTelemetry?
        if let tURL = item.telemetryURL, let data = try? Data(contentsOf: tURL) {
            telemetry = try? JSONDecoder().decode(RecordingTelemetry.self, from: data)
        }
        let fallbackTel = RecordingTelemetry(
            captureWidth: max(item.pixelWidth, 640),
            captureHeight: max(item.pixelHeight, 360),
            duration: max(item.duration ?? 2.0, 0.5)
        )
        let tel = telemetry ?? fallbackTel
        let autoZooms = StudioVideoExporter.generateAutoSmartZooms(from: tel)
        let project = StudioProject(
            title: item.title,
            videoPath: item.filePath,
            webcamPath: item.webcamPath,
            telemetry: tel,
            zoomSegments: autoZooms
        )
        studioManager.openStudio(
            project: project,
            settingsStore: settingsStore,
            callbacks: StudioEditorCallbacks(
                onExportCompleted: { [weak self] url, format, w, h, dur in
                    guard let self else { return }
                    if let saved = try? self.historyStore.addMedia(
                        kind: format == .gif ? .gif : .video,
                        sourceFileURL: url,
                        title: url.deletingPathExtension().lastPathComponent,
                        pixelWidth: w,
                        pixelHeight: h,
                        duration: dur
                    ) {
                        self.quickAccess.present(item: saved)
                    }
                },
                onCloudUploadVideo: { [weak self] url, title in
                    self?.uploadFileURLToCloud(url, title: title, kind: .video)
                }
            )
        )
    }

    public func openStudioEditor(videoURL: URL) {
        Task {
            let asset = AVURLAsset(url: videoURL)
            let duration = (try? await asset.load(.duration).seconds) ?? 3.0
            var width = 1280, height = 720
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize) {
                width = Int(abs(size.width))
                height = Int(abs(size.height))
            }
            let tel = RecordingTelemetry(captureWidth: width, captureHeight: height, duration: max(0.5, duration))
            let project = StudioProject(title: videoURL.deletingPathExtension().lastPathComponent, videoPath: videoURL.path, telemetry: tel)
            studioManager.openStudio(
                project: project,
                settingsStore: settingsStore,
                callbacks: StudioEditorCallbacks(
                    onExportCompleted: { [weak self] url, format, w, h, dur in
                        guard let self else { return }
                        if let saved = try? self.historyStore.addMedia(kind: format == .gif ? .gif : .video, sourceFileURL: url, pixelWidth: w, pixelHeight: h, duration: dur) {
                            self.quickAccess.present(item: saved)
                        }
                    },
                    onCloudUploadVideo: { [weak self] url, title in
                        self?.uploadFileURLToCloud(url, title: title, kind: .video)
                    }
                )
            )
        }
    }

    public func pinCaptureItem(_ item: CaptureItem) {
        if let cg = ImageExporter.loadCGImage(from: item.fileURL) {
            pinnedManager.pin(image: cg, title: item.title)
        }
    }

    public func pinFromClipboard() {
        switch pinnedManager.pinFromClipboard() {
        case .pinnedImage:
            SoundEffectPlayer.playShutter(enabled: settingsStore.settings.playSounds)
        case .pinnedColor(let hex):
            SoundEffectPlayer.playShutter(enabled: settingsStore.settings.playSounds)
            showToast("已贴出色卡：\(hex)")
        case .pinnedText:
            SoundEffectPlayer.playShutter(enabled: settingsStore.settings.playSounds)
        case .empty:
            showToast("剪贴板为空（支持贴图图片、色值或文本）")
        }
    }

    public func runOCROnItem(_ item: CaptureItem) {
        guard let cg = ImageExporter.loadCGImage(from: item.fileURL) else { return }
        Task { await performOCR(on: cg, updateHistoryItemID: item.id) }
    }

    public func uploadItemToCloud(_ item: CaptureItem) {
        Task {
            do {
                let shared = try await cloudService.publish(
                    fileURL: item.fileURL,
                    title: item.title,
                    kind: item.kind,
                    settings: settingsStore.settings,
                    tags: item.tags
                )
                historyStore.updateCloudShare(for: item.id, url: shared.shareURL, shareID: shared.id)
                if settingsStore.settings.cloudCopyLinkAfterUpload {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shared.shareURL, forType: .string)
                }
                SoundEffectPlayer.playCopy(enabled: settingsStore.settings.playSounds)
                showToast("已复制链接：\(shared.shareURL)")
            } catch {
                showToast("云端上传失败：\(error.localizedDescription)")
            }
        }
    }

    private func uploadCGImageToCloud(_ image: CGImage, title: String) {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try? ImageExporter.write(image: image, to: temp, format: .png)
        uploadFileURLToCloud(temp, title: title, kind: .screenshot)
    }

    private func uploadFileURLToCloud(_ url: URL, title: String, kind: CaptureKind) {
        Task {
            do {
                let shared = try await cloudService.publish(
                    fileURL: url,
                    title: title,
                    kind: kind,
                    settings: settingsStore.settings
                )
                if settingsStore.settings.cloudCopyLinkAfterUpload {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shared.shareURL, forType: .string)
                }
                SoundEffectPlayer.playCopy(enabled: settingsStore.settings.playSounds)
                showToast("已复制链接：\(shared.shareURL)")
            } catch {
                showToast("云端上传失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Windows & Utilities

    public func openAnnotateFromFileDialog() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, UTType(filenameExtension: ChengYingProject.fileExtension) ?? .data]
        if panel.runModal() == .OK, let url = panel.url {
            openFile(url)
        }
    }

    public func openStudioFromFileDialog() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        if panel.runModal() == .OK, let url = panel.url {
            openStudioEditor(videoURL: url)
        }
    }

    public func showHistory() {
        historyWindow.show(
            historyStore: historyStore,
            callbacks: CaptureHistoryCallbacks(
                onRestore: { [weak self] item in self?.quickAccess.present(item: item) },
                onCopy: { [weak self] item in self?.copyCaptureItem(item) },
                onAnnotate: { [weak self] item in self?.openEditorForItem(item) },
                onPin: { [weak self] item in self?.pinCaptureItem(item) },
                onCloudUpload: { [weak self] item in self?.uploadItemToCloud(item) },
                onDelete: { [weak self] id in self?.historyStore.delete(id: id) }
            )
        )
    }

    public func showSettings(tab: SettingsTab = .general) {
        settingsWindow.show(
            initialTab: tab,
            settingsStore: settingsStore,
            historyStore: historyStore,
            cloudService: cloudService,
            onShortcutsChanged: { [weak self] in
                guard let self else { return }
                self.hotkeyManager.registerAll(from: self.settingsStore.settings.shortcuts)
                self.menuBar?.rebuildMenu()
            },
            onDockVisibilityChanged: { [weak self] visible in
                self?.applyDockVisibility(visible)
            },
            onTestURLAction: { [weak self] action in
                self?.handleURLAction(action)
            },
            onOpenPermissions: { [weak self] in
                self?.showPermissions()
            }
        )
    }

    public func showPermissions() {
        permissionsController.show()
    }

    public func toggleDesktopIcons() {
        let hidden = desktopIconsManager.toggle(method: settingsStore.settings.desktopIconHideMethod)
        menuBar?.rebuildMenu()
        showToast(hidden ? "已隐藏桌面图标" : "已恢复桌面图标")
    }

    public func restoreRecentlyClosedOverlay() {
        if quickAccess.restoreRecentlyClosed() {
            menuBar?.rebuildMenu()
        } else {
            showToast("暂无可恢复的最近浮层")
        }
    }

    public func toggleTemporarilyHideOverlays() {
        let hidden = quickAccess.toggleTemporarilyHide()
        menuBar?.rebuildMenu()
        showToast(hidden ? "已临时隐藏浮层" : "已恢复显示浮层")
    }

    public func unlockAllPinned() {
        pinnedManager.unlockAll()
        menuBar?.rebuildMenu()
        showToast("已解锁所有置顶贴图")
    }

    private func ensureScreenPermissionOrPrompt() -> Bool {
        if ScreenCaptureService.checkPermissions().screenRecording {
            return true
        }
        ScreenCaptureService.requestScreenRecordingPermission()
        showPermissions()
        return false
    }

    /// Sleek macOS 26/27 Liquid Glass floating HUD notification pill.
    public func showToast(_ message: String) {
        if let old = toastPanel {
            LiquidGlassHosting.teardownContentView(of: old)
            old.orderOut(nil)
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let width: CGFloat = min(460, max(220, CGFloat(message.count) * 9.0 + 64))
        let height: CGFloat = 40
        let panel = NonActivatingPanel(
            contentRect: NSRect(
                x: screen.visibleFrame.midX - width * 0.5,
                y: screen.visibleFrame.maxY - 82,
                width: width,
                height: height
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = LiquidGlassHosting.makePanelContent(
            rootView: HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(Color(hex: "#2563EB"))
                Text(message)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity),
            cornerRadius: 20,
            interactive: false
        )
        OverlayWindowRegistry.shared.register(panel)
        panel.orderFrontRegardless()
        toastPanel = panel

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self, weak panel] in
            guard let panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 0
            }, completionHandler: {
                OverlayWindowRegistry.shared.unregister(panel)
                LiquidGlassHosting.teardownContentView(of: panel)
                panel.orderOut(nil)
                if self?.toastPanel === panel {
                    self?.toastPanel = nil
                }
            })
        }
    }
}

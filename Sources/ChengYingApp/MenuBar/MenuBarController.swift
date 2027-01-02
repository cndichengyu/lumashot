import AppKit
import Foundation
import ChengYingCore

/// Native macOS 14–27 Menu Bar controller featuring `NSMenuItem.sectionHeader(title:)`,
/// real right-aligned macOS shortcut glyphs (`keyEquivalent` + `keyEquivalentModifierMask`),
/// and live pulsing recording timer indicator.
@MainActor
public final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private weak var coordinator: AppCoordinator?

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configureIdleIcon()
        rebuildMenu()
    }

    public func configureIdleIcon() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        if let symbol = NSImage(systemSymbolName: "viewfinder.circle.fill", accessibilityDescription: "澄影") {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            let img = symbol.withSymbolConfiguration(config)
            img?.isTemplate = true
            button.image = img
        }
        button.imagePosition = .imageOnly
    }

    public func updateRecordingIndicator(duration: TimeInterval, isPaused: Bool) {
        guard let button = statusItem.button else { return }
        let total = max(0, Int(duration))
        let mins = total / 60
        let secs = total % 60
        let timeStr = String(format: "%d:%02d", mins, secs)

        let attr = NSMutableAttributedString()
        let dotColor: NSColor = isPaused ? .systemOrange : .systemRed
        attr.append(NSAttributedString(string: "● ", attributes: [
            .foregroundColor: dotColor,
            .font: NSFont.systemFont(ofSize: 11, weight: .bold)
        ]))
        attr.append(NSAttributedString(string: timeStr, attributes: [
            .foregroundColor: NSColor.labelColor,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        ]))
        button.image = nil
        button.attributedTitle = attr
    }

    public func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        guard let coord = coordinator else {
            statusItem.menu = menu
            return
        }

        // Active Recording Controls
        if coord.isRecording {
            menu.addItem(NSMenuItem.sectionHeader(title: "正在录制"))
            menu.addItem(makeItem(title: "停止录制", symbol: "stop.circle.fill", action: #selector(stopRecording)))
            menu.addItem(makeItem(title: coord.isRecordingPaused ? "继续录制" : "暂停录制", symbol: "pause.circle", action: #selector(togglePauseRecording)))
            menu.addItem(makeItem(title: "重新录制", symbol: "arrow.counterclockwise", action: #selector(restartRecording)))
            menu.addItem(makeItem(title: "丢弃录制", symbol: "trash", action: #selector(discardRecording)))
            menu.addItem(.separator())
        }

        // Section 1: Capture
        menu.addItem(NSMenuItem.sectionHeader(title: "捕获"))
        menu.addItem(makeItem(title: "全能模式", symbol: "sparkles.rectangle.stack", shortcutAction: .allInOne, action: #selector(triggerAllInOne)))
        menu.addItem(makeItem(title: "区域截图", symbol: "dashed", shortcutAction: .captureArea, action: #selector(triggerCaptureArea)))
        let prevItem = makeItem(title: "上次区域截图", symbol: "arrow.uturn.backward.square", shortcutAction: .capturePreviousArea, action: #selector(triggerCapturePreviousArea))
        prevItem.isEnabled = coord.settingsStore.settings.lastSelection != nil
        menu.addItem(prevItem)
        menu.addItem(makeItem(title: "全屏截图", symbol: "macwindow.on.rectangle", shortcutAction: .captureFullscreen, action: #selector(triggerCaptureFullscreen)))
        menu.addItem(makeItem(title: "窗口截图", symbol: "macwindow", shortcutAction: .captureWindow, action: #selector(triggerCaptureWindow)))
        menu.addItem(makeItem(title: "滚动长截图", symbol: "arrow.up.and.down.text.horizontal", shortcutAction: .scrollingCapture, action: #selector(triggerScrollingCapture)))
        menu.addItem(makeItem(title: "识别文字 (OCR)", symbol: "text.viewfinder", shortcutAction: .captureTextOCR, action: #selector(triggerCaptureOCR)))

        let timerParent = NSMenuItem(title: "定时截图", action: nil, keyEquivalent: "")
        timerParent.image = symbolImage("timer")
        let timerSub = NSMenu()
        for sec in [3, 5, 10] {
            let item = NSMenuItem(title: "\(sec) 秒倒计时", action: #selector(triggerSelfTimerOption(_:)), keyEquivalent: "")
            item.tag = sec
            item.target = self
            timerSub.addItem(item)
        }
        timerParent.submenu = timerSub
        menu.addItem(timerParent)

        menu.addItem(.separator())

        // Section 2: Recording & Creation
        menu.addItem(NSMenuItem.sectionHeader(title: "录屏与创作"))
        menu.addItem(makeItem(title: "录制屏幕", symbol: "record.circle", shortcutAction: .recordScreen, action: #selector(triggerRecordScreen)))
        menu.addItem(makeItem(title: "打开图片或工程标注…", symbol: "pencil.and.outline", action: #selector(openAnnotateFromFile)))
        menu.addItem(makeItem(title: "在演播室中打开视频…", symbol: "film", action: #selector(openStudioFromFile)))
        menu.addItem(makeItem(title: "从剪贴板贴图置顶", symbol: "pin.fill", shortcutAction: .pinFromClipboard, action: #selector(pinFromClipboard)))
        menu.addItem(makeItem(title: "捕获历史…", symbol: "clock.arrow.circlepath", shortcutAction: .openHistory, action: #selector(openHistory)))

        let restoreItem = makeItem(title: "恢复最近关闭的浮层", symbol: "arrow.counterclockwise.circle", shortcutAction: .restoreRecentlyClosed, action: #selector(restoreRecentlyClosed))
        restoreItem.isEnabled = coord.hasRecentlyClosedOverlay
        menu.addItem(restoreItem)

        menu.addItem(.separator())

        // Section 3: Desktop & Overlays
        menu.addItem(NSMenuItem.sectionHeader(title: "桌面与浮层"))
        let hideIconsItem = makeItem(
            title: coord.isDesktopIconsHidden ? "显示桌面图标" : "隐藏桌面图标",
            symbol: coord.isDesktopIconsHidden ? "eye" : "eye.slash",
            shortcutAction: .toggleDesktopIcons,
            action: #selector(toggleDesktopIcons)
        )
        hideIconsItem.state = coord.isDesktopIconsHidden ? .on : .off
        menu.addItem(hideIconsItem)

        let hideOverlaysItem = makeItem(
            title: "临时隐藏快捷浮层",
            symbol: "rectangle.stack.badge.minus",
            shortcutAction: .toggleHideOverlays,
            action: #selector(toggleHideOverlays)
        )
        hideOverlaysItem.state = coord.areOverlaysHidden ? .on : .off
        menu.addItem(hideOverlaysItem)

        if coord.hasLockedPinnedWindows {
            menu.addItem(makeItem(title: "解锁所有置顶贴图", symbol: "lock.open.fill", shortcutAction: .unlockAllPinned, action: #selector(unlockAllPinned)))
        }

        menu.addItem(.separator())

        menu.addItem(makeItem(title: "偏好设置…", symbol: "gearshape", keyEquivalent: ",", action: #selector(openSettings)))
        menu.addItem(makeItem(title: "权限状态…", symbol: "shield.checkered", action: #selector(openPermissions)))
        menu.addItem(.separator())
        menu.addItem(makeItem(title: "退出澄影", symbol: "power", keyEquivalent: "q", action: #selector(quitApp)))

        statusItem.menu = menu
    }

    private func makeItem(
        title: String,
        symbol: String,
        shortcutAction: ShortcutAction? = nil,
        keyEquivalent: String = "",
        action: Selector
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.image = symbolImage(symbol)

        // Apply authentic macOS right-aligned native shortcut key glyphs
        if let shortcutAction, let binding = coordinator?.settingsStore.settings.shortcuts[shortcutAction] {
            item.keyEquivalent = binding.keyDisplay.lowercased()
            var mask: NSEvent.ModifierFlags = []
            if (binding.modifiers & ShortcutBinding.cmdFlag) != 0 { mask.insert(.command) }
            if (binding.modifiers & ShortcutBinding.shiftFlag) != 0 { mask.insert(.shift) }
            if (binding.modifiers & ShortcutBinding.optionFlag) != 0 { mask.insert(.option) }
            if (binding.modifiers & ShortcutBinding.controlFlag) != 0 { mask.insert(.control) }
            item.keyEquivalentModifierMask = mask
        }

        return item
    }

    private func symbolImage(_ name: String) -> NSImage? {
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        img?.isTemplate = true
        return img
    }

    // MARK: - Menu Actions

    @objc private func triggerAllInOne() { coordinator?.startAllInOne(initialMode: .area) }
    @objc private func triggerCaptureArea() { coordinator?.startAllInOne(initialMode: .area) }
    @objc private func triggerCapturePreviousArea() { coordinator?.capturePreviousArea() }
    @objc private func triggerCaptureFullscreen() { coordinator?.captureFullscreen() }
    @objc private func triggerCaptureWindow() { coordinator?.startAllInOne(initialMode: .window) }
    @objc private func triggerScrollingCapture() { coordinator?.startAllInOne(initialMode: .scrolling) }
    @objc private func triggerCaptureOCR() { coordinator?.startAllInOne(initialMode: .ocr) }
    @objc private func triggerSelfTimerOption(_ sender: NSMenuItem) { coordinator?.startSelfTimer(seconds: sender.tag) }
    @objc private func triggerRecordScreen() { coordinator?.startAllInOne(initialMode: .record) }
    @objc private func stopRecording() { coordinator?.stopRecording() }
    @objc private func togglePauseRecording() { coordinator?.togglePauseRecording() }
    @objc private func restartRecording() { coordinator?.restartRecording() }
    @objc private func discardRecording() { coordinator?.discardRecording() }
    @objc private func openAnnotateFromFile() { coordinator?.openAnnotateFromFileDialog() }
    @objc private func openStudioFromFile() { coordinator?.openStudioFromFileDialog() }
    @objc private func pinFromClipboard() { coordinator?.pinFromClipboard() }
    @objc private func openHistory() { coordinator?.showHistory() }
    @objc private func restoreRecentlyClosed() { coordinator?.restoreRecentlyClosedOverlay() }
    @objc private func toggleDesktopIcons() { coordinator?.toggleDesktopIcons() }
    @objc private func toggleHideOverlays() { coordinator?.toggleTemporarilyHideOverlays() }
    @objc private func unlockAllPinned() { coordinator?.unlockAllPinned() }
    @objc private func openSettings() { coordinator?.showSettings() }
    @objc private func openPermissions() { coordinator?.showPermissions() }
    @objc private func quitApp() { NSApp.terminate(nil) }
}

import CoreGraphics
import Foundation
import Testing
@testable import ChengYingCore

@Suite("CoordinateConverter, URLSchemeRouter & SettingsStore")
struct CoordinateAndModelTests {
    @Test("Round-trip AppKit <-> CoreGraphics coordinates on primary display")
    func primaryDisplayRoundTrip() {
        let primaryHeight: CGFloat = 900
        let appKitRect = CGRect(x: 120, y: 150, width: 400, height: 300)
        let cgRect = CoordinateConverter.appKitToCG(rect: appKitRect, primaryDisplayHeight: primaryHeight)

        #expect(cgRect.origin.x == 120)
        #expect(cgRect.origin.y == 450) // 900 - (150 + 300)
        #expect(cgRect.size == CGSize(width: 400, height: 300))

        let back = CoordinateConverter.cgToAppKit(rect: cgRect, primaryDisplayHeight: primaryHeight)
        #expect(back == appKitRect)
    }

    @Test("Multi-monitor display-local CG conversion with negative origin secondary display")
    func multiMonitorNegativeOrigin() {
        let primary = DisplayGeometry(displayID: 1, appKitFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scaleFactor: 2.0, isPrimary: true)
        let leftSecondary = DisplayGeometry(displayID: 2, appKitFrame: CGRect(x: -1920, y: 100, width: 1920, height: 1080), scaleFactor: 2.0, isPrimary: false)

        // Selection inside left secondary display
        let selection = CGRect(x: -1500, y: 300, width: 500, height: 400)
        let best = CoordinateConverter.bestDisplay(forAppKitRect: selection, displays: [primary, leftSecondary])
        #expect(best?.displayID == 2)

        let local = CoordinateConverter.appKitToDisplayLocalCG(
            rect: selection,
            display: leftSecondary,
            primaryDisplayHeight: 900
        )
        #expect(local.origin.x == 420)  // -1500 - (-1920)
        #expect(local.origin.y == 480)  // secondary top in AppKit is 1180; selection top is 700 -> 1180 - 700 = 480
        #expect(local.width == 500)
        #expect(local.height == 400)

        let px = CoordinateConverter.pixelSize(for: local, scaleFactor: leftSecondary.scaleFactor)
        #expect(px.width == 1000)
        #expect(px.height == 800)
    }

    @Test("URLSchemeRouter parses all ChengYing URL commands and parameters")
    func urlSchemeParsing() {
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://capture-menu")!) == .allInOne)
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://capture-area?action=copy")!) == .captureArea(action: "copy"))
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://capture-previous-area")!) == .capturePreviousArea(action: nil))
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://capture-fullscreen")!) == .captureFullscreen(action: nil))
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://capture-window")!) == .captureWindow(action: nil))
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://capture-scroll")!) == .scrollingCapture(action: nil))
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://capture-text")!) == .captureText)
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://self-timer?seconds=10")!) == .selfTimer(seconds: 10))
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://record-screen")!) == .recordScreen)
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://open-editor?filepath=/tmp/a.png")!) == .openAnnotate(filepath: "/tmp/a.png"))
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://open-history")!) == .openHistory)
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://toggle-desktop-icons")!) == .toggleDesktopIcons)
        #expect(URLSchemeRouter.parse(url: URL(string: "chengying://restore-recently-closed")!) == .restoreRecentlyClosed)
        #expect(URLSchemeRouter.parse(url: URL(string: "https://github.com/cndichengyu/chengying/capture-menu")!) == nil)
    }

    @Test("SettingsStore persists modified settings and custom presets cleanly")
    func settingsStorePersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("chengying-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SettingsStore(storageDirectory: tempDir)
        store.settings.recordingFPS = 30
        store.settings.overlayCorner = .topRight
        store.addFavoriteColor(CodableColor(hex: "#123456"))
        store.saveBackgroundPreset(name: "Test Brand", configuration: BackgroundConfiguration(enabled: true, kind: .solid, solidColor: .accentBlue))
        store.save()

        let reloaded = SettingsStore(storageDirectory: tempDir)
        #expect(reloaded.settings.recordingFPS == 30)
        #expect(reloaded.settings.overlayCorner == .topRight)
        #expect(reloaded.settings.favoriteColors.contains(CodableColor(hex: "#123456")))
        #expect(reloaded.settings.backgroundPresets.contains(where: { $0.name == "Test Brand" }))
    }

    @Test("CodableColor hex parsing and formatting")
    func colorHexRoundTrip() {
        let blue = CodableColor(hex: "#2563EB")
        #expect(blue.hexString == "#2563EB")
        let alphaColor = CodableColor(hex: "#2563EB80")
        #expect(abs(alphaColor.alpha - (128.0 / 255.0)) < 0.01)
    }
}

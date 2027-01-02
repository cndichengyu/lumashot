import AppKit
import ChengYingCore
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public private(set) var coordinator: AppCoordinator?
    private let selfCheckMode: Bool

    public init(selfCheckMode: Bool = false) {
        self.selfCheckMode = selfCheckMode
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Register Apple Event handler for `chengying://` URL scheme
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )

        let coord = AppCoordinator()
        self.coordinator = coord
        coord.startUI()

        if selfCheckMode {
            // Verify all core subsystems initialized cleanly without crashing, then exit 0
            let perms = ScreenCaptureService.checkPermissions()
            let sampleAction = URLSchemeRouter.parse(url: URL(string: "chengying://capture-menu")!)
            guard sampleAction == .allInOne, BackgroundCatalog.gradients.count == 20 else {
                fputs("ChengYing self-check failed\n", stderr)
                exit(1)
            }
            let rssMB = String(format: "%.1f", MemoryDiagnostics.currentFootprintMB())
            print("ChengYing self-check OK | rssMB=\(rssMB) | gradients=\(BackgroundCatalog.gradients.count) | shortcuts=\(coord.settingsStore.settings.shortcuts.count) | history=\(coord.historyStore.items.count) | screenPerm=\(perms.screenRecording)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSApp.terminate(nil)
            }
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == URLSchemeRouter.scheme {
                if let action = URLSchemeRouter.parse(url: url) {
                    coordinator?.handleURLAction(action)
                }
            } else if url.isFileURL {
                coordinator?.openFile(url)
            }
        }
    }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString),
              let action = URLSchemeRouter.parse(url: url) else {
            return
        }
        coordinator?.handleURLAction(action)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coordinator?.settingsStore.save()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Menu-bar app stays alive when editor/settings windows close!
        false
    }
}

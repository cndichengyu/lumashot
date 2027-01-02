import Foundation

public final class DesktopIconsManager: @unchecked Sendable {
    public private(set) var isHidden: Bool = false
    private var previousFinderCreateDesktop: Bool = true
    private var temporaryHideDepth: Int = 0
    private var activeMethod: DesktopIconHideMethod = .instantOverlay

    /// Hook invoked by ChengYingApp to show/hide the zero-flicker desktop cover overlay windows.
    public var onOverlayVisibilityChanged: ((Bool) -> Void)?

    public init() {}

    public func setHidden(_ hide: Bool, method: DesktopIconHideMethod) {
        activeMethod = method
        guard hide != isHidden else { return }
        isHidden = hide

        switch method {
        case .instantOverlay:
            onOverlayVisibilityChanged?(hide)
        case .finderRestart:
            if hide {
                previousFinderCreateDesktop = readFinderCreateDesktop()
                writeFinderCreateDesktop(false)
            } else {
                writeFinderCreateDesktop(previousFinderCreateDesktop)
            }
        }
    }

    public func toggle(method: DesktopIconHideMethod) -> Bool {
        setHidden(!isHidden, method: method)
        return isHidden
    }

    /// Reference-counted temporary hide for screenshots / screen recordings.
    public func beginTemporaryHide(method: DesktopIconHideMethod) {
        if temporaryHideDepth == 0 && !isHidden {
            setHidden(true, method: method)
        }
        temporaryHideDepth += 1
    }

    public func endTemporaryHide() {
        guard temporaryHideDepth > 0 else { return }
        temporaryHideDepth -= 1
        if temporaryHideDepth == 0 && isHidden {
            setHidden(false, method: activeMethod)
        }
    }

    private func readFinderCreateDesktop() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = ["read", "com.apple.finder", "CreateDesktop"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if output == "0" || output == "false" {
                return false
            }
            return true
        } catch {
            return true
        }
    }

    private func writeFinderCreateDesktop(_ value: Bool) {
        let writeTask = Process()
        writeTask.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        writeTask.arguments = ["write", "com.apple.finder", "CreateDesktop", "-bool", value ? "true" : "false"]
        try? writeTask.run()
        writeTask.waitUntilExit()

        let restartTask = Process()
        restartTask.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        restartTask.arguments = ["Finder"]
        try? restartTask.run()
        restartTask.waitUntilExit()
    }
}

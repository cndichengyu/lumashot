import AppKit
import Foundation

@MainActor
public enum SoundEffectPlayer {
    public static func playShutter(enabled: Bool) {
        guard enabled else { return }
        if let url = URL(string: "file:///System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen%20Capture.aif"),
           let sound = NSSound(contentsOf: url, byReference: true) {
            sound.volume = 0.7
            sound.play()
        } else {
            NSSound(named: "Tink")?.play()
        }
    }

    public static func playCopy(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: "Pop")?.play()
    }

    public static func playTick(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: "Tink")?.play()
    }

    public static func playRecordingStart(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: "Morse")?.play()
    }

    public static func playRecordingStop(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: "Glass")?.play()
    }
}

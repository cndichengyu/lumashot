import Carbon
import ChengYingCore
import Foundation

/// Registers native global macOS keyboard shortcuts via Carbon `RegisterEventHotKey`
/// (works reliably across all apps without requiring Accessibility permission).
@MainActor
public final class HotkeyManager {
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var idToAction: [UInt32: ShortcutAction] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x43485947 // 'CHYG'

    public var onActionTriggered: ((ShortcutAction) -> Void)?

    public init() {
        installHandler()
    }

    deinit {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData in
            guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            Task { @MainActor in
                manager.handleHotKey(id: id)
            }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        if let action = idToAction[id] {
            onActionTriggered?(action)
        }
    }

    public func registerAll(from shortcuts: [ShortcutAction: ShortcutBinding]) {
        unregisterAll()
        var nextID: UInt32 = 1
        for action in ShortcutAction.allCases {
            guard let binding = shortcuts[action] else { continue }
            var carbonMods: UInt32 = 0
            if (binding.modifiers & ShortcutBinding.cmdFlag) != 0 { carbonMods |= UInt32(cmdKey) }
            if (binding.modifiers & ShortcutBinding.shiftFlag) != 0 { carbonMods |= UInt32(shiftKey) }
            if (binding.modifiers & ShortcutBinding.optionFlag) != 0 { carbonMods |= UInt32(optionKey) }
            if (binding.modifiers & ShortcutBinding.controlFlag) != 0 { carbonMods |= UInt32(controlKey) }

            let hkID = EventHotKeyID(signature: signature, id: nextID)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                binding.keyCode,
                carbonMods,
                hkID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[nextID] = ref
                idToAction[nextID] = action
            }
            nextID += 1
        }
    }

    public func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        idToAction.removeAll()
    }
}

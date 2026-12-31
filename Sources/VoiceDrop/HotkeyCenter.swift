import Carbon.HIToolbox
import VoiceDropCore

/// One global hotkey through Carbon's RegisterEventHotKey. Delivers both
/// pressed and released events. Needs no Accessibility or Input Monitoring
/// permission, because it only sees this one key combination.
@MainActor
final class HotkeyCenter {
    var onPressed: (() -> Void)?
    var onReleased: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private static let signature: OSType = 0x5644_5250  // "VDRP"

    /// Returns false when the combination could not be registered (for
    /// example because another app already owns it).
    func register(_ hotkey: Hotkey) -> Bool {
        unregister()

        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(), HotkeyCenter.handler, types.count, &types, selfPtr, &handlerRef)
        guard status == noErr else {
            FileLog.error("hotkey handler not installed", code: status)
            return false
        }

        let id = EventHotKeyID(signature: HotkeyCenter.signature, id: 1)
        let reg = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard reg == noErr else {
            FileLog.error("hotkey not registered", code: reg)
            unregister()
            return false
        }
        return true
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
        hotKeyRef = nil
        handlerRef = nil
    }

    /// Carbon calls this on the main thread (application event target).
    private static let handler: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }
        let kind = GetEventKind(event)
        let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
        MainActor.assumeIsolated {
            if kind == UInt32(kEventHotKeyPressed) {
                center.onPressed?()
            } else if kind == UInt32(kEventHotKeyReleased) {
                center.onReleased?()
            }
        }
        return noErr
    }
}

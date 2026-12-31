import Carbon.HIToolbox
import VoiceDropCore

/// One global hotkey through Carbon's RegisterEventHotKey. Delivers both
/// pressed and released events. Needs no Accessibility or Input Monitoring
/// permission, because it only sees this one key combination.
@MainActor
final class HotkeyCenter {
    var onPressed: (() -> Void)?
    var onReleased: (() -> Void)?

    /// The combination that is registered right now, if any.
    private(set) var active: Hotkey?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var nextID: UInt32 = 1
    private static let signature: OSType = 0x5644_5250  // "VDRP"

    /// Registers `hotkey`. On failure (another app owns it) the previous
    /// registration stays in place and false comes back.
    @discardableResult
    func register(_ hotkey: Hotkey) -> Bool {
        if hotkey == active, hotKeyRef != nil { return true }
        guard installHandler() else { return false }

        var newRef: EventHotKeyRef?
        let id = EventHotKeyID(signature: HotkeyCenter.signature, id: nextID)
        nextID += 1
        let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, id, GetApplicationEventTarget(), 0, &newRef)
        guard status == noErr, let newRef else {
            FileLog.error("hotkey not registered", code: status)
            return false
        }
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = newRef
        active = hotkey
        return true
    }

    /// Lets go of the combination (for example while a new one is recorded).
    func suspend() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        active = nil
    }

    func unregister() {
        suspend()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
    }

    private func installHandler() -> Bool {
        if handlerRef != nil { return true }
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
        return true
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

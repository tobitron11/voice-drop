import Carbon.HIToolbox
import VoiceDropCore

/// The key cap for a virtual key code on the current keyboard layout, so a
/// German layout shows Z where the US position is "y".
enum KeyboardLayout {
    /// nil for named keys (Space, F5, arrows) and when the layout can't tell.
    static func label(for hotkey: Hotkey) -> String? {
        guard hotkey.keyName.count == 1 else { return nil }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> String? in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout, UInt16(hotkey.keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s.uppercased()
        }
    }

    static func display(_ hotkey: Hotkey) -> String {
        hotkey.display(keyLabel: label(for: hotkey))
    }
}

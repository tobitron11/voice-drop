/// Turns one recorded key-down (key code plus NSEvent modifier flags) into a
/// Hotkey, or says in short German why not.
public enum HotkeyCapture {
    // NSEvent.ModifierFlags raw values, copied so the core needs no AppKit.
    public static let cocoaShift: UInt = 1 << 17
    public static let cocoaControl: UInt = 1 << 18
    public static let cocoaOption: UInt = 1 << 19
    public static let cocoaCommand: UInt = 1 << 20

    public enum Refusal: Error, Equatable, Sendable {
        /// Neither ⌘, ⌃ nor ⌥ held (shift alone isn't enough).
        case needsModifier
        /// A shortcut macOS or every app already uses.
        case systemShortcut(String)
        /// A key the spec format doesn't know.
        case unsupportedKey

        public var hint: String {
            switch self {
            case .needsModifier: return L10n.t("Mindestens ⌘, ⌃ oder ⌥ dazunehmen.")
            case .systemShortcut(let display): return L10n.t("%@ gehört dem System. Bitte ein anderes.", display)
            case .unsupportedKey: return L10n.t("Diese Taste geht nicht. Buchstabe, Zahl, Leertaste oder F-Taste nehmen.")
            }
        }
    }

    /// Well-known shortcuts that must not become a hold-to-talk key, as specs.
    public static let reservedSpecs: Set<String> = [
        "cmd+q", "cmd+w", "cmd+tab", "cmd+space",
        "shift+cmd+tab", "ctrl+space", "cmd+h", "cmd+m", "opt+cmd+escape", "shift+cmd+q",
    ]

    public static func carbonModifiers(fromCocoa flags: UInt) -> UInt32 {
        var m: UInt32 = 0
        if flags & cocoaControl != 0 { m |= Hotkey.control }
        if flags & cocoaOption != 0 { m |= Hotkey.option }
        if flags & cocoaShift != 0 { m |= Hotkey.shift }
        if flags & cocoaCommand != 0 { m |= Hotkey.command }
        return m
    }

    /// Caps Lock, fn and the numeric-pad bit are ignored.
    public static func hotkey(keyCode: UInt16, cocoaModifiers flags: UInt) -> Result<Hotkey, Refusal> {
        let modifiers = carbonModifiers(fromCocoa: flags)
        guard modifiers & (Hotkey.command | Hotkey.control | Hotkey.option) != 0 else {
            return .failure(.needsModifier)
        }
        guard let name = Hotkey.keyName(forKeyCode: UInt32(keyCode)) else {
            return .failure(.unsupportedKey)
        }
        let hotkey = Hotkey(keyCode: UInt32(keyCode), modifiers: modifiers, keyName: name)
        if reservedSpecs.contains(hotkey.spec) {
            return .failure(.systemShortcut(hotkey.display))
        }
        return .success(hotkey)
    }
}

import Foundation

/// A global hotkey as Carbon's RegisterEventHotKey wants it: a virtual key code
/// and a modifier mask. Parsed from strings like "ctrl+opt+space".
///
/// The modifier and key code values are the Carbon constants (Events.h). They
/// are copied here so the core stays free of Carbon and AppKit.
public struct Hotkey: Equatable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32
    /// The key name as parsed, lowercased, e.g. "space" or "k".
    public let keyName: String

    public static let defaultSpec = "ctrl+opt+space"
    public static let `default` = try! Hotkey.parse(defaultSpec)

    public init(keyCode: UInt32, modifiers: UInt32, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    // Carbon modifier masks (cmdKey, shiftKey, optionKey, controlKey).
    public static let command: UInt32 = 0x0100
    public static let shift: UInt32 = 0x0200
    public static let option: UInt32 = 0x0800
    public static let control: UInt32 = 0x1000

    public enum ParseError: Error, Equatable {
        case empty
        case unknownModifier(String)
        case unknownKey(String)
        case missingKey
        case multipleKeys
        case noModifier
    }

    /// Parses "ctrl+opt+space", "cmd+shift+k", "control + option + f5".
    /// Case and spaces around "+" do not matter. At least one modifier is
    /// required so a plain key never gets swallowed system-wide.
    public static func parse(_ spec: String) throws(ParseError) -> Hotkey {
        let parts = spec.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.allSatisfy(\.isEmpty) { throw .empty }

        var modifiers: UInt32 = 0
        var key: (name: String, code: UInt32)?
        for (index, part) in parts.enumerated() {
            if part.isEmpty { throw .missingKey }
            if let mod = modifierNames[part] {
                modifiers |= mod
            } else if let code = keyCodes[part] {
                if key != nil { throw .multipleKeys }
                key = (part, code)
            } else if index == parts.count - 1 {
                throw .unknownKey(part)
            } else {
                throw .unknownModifier(part)
            }
        }
        guard let key else { throw .missingKey }
        guard modifiers != 0 else { throw .noModifier }
        return Hotkey(keyCode: key.code, modifiers: modifiers, keyName: key.name)
    }

    /// Short form for the menu, e.g. "⌃⌥Space". Order follows macOS menus.
    public var display: String { display(keyLabel: nil) }

    /// Like `display`, but with the key cap from the current keyboard layout
    /// (key names in the spec are US key positions: on a German layout the
    /// key "y" is labelled Z).
    public func display(keyLabel: String?) -> String {
        keyCaps(keyLabel: keyLabel).joined()
    }

    /// One cap per modifier (⌃ ⌥ ⇧ ⌘), then one for the key: the layout label
    /// when given, else its name ("Space", "F5", "K"; escape shows as "Esc").
    public func keyCaps(keyLabel: String?) -> [String] {
        var caps: [String] = []
        if modifiers & Hotkey.control != 0 { caps.append("⌃") }
        if modifiers & Hotkey.option != 0 { caps.append("⌥") }
        if modifiers & Hotkey.shift != 0 { caps.append("⇧") }
        if modifiers & Hotkey.command != 0 { caps.append("⌘") }
        if let keyLabel, !keyLabel.isEmpty { return caps + [keyLabel.uppercased()] }
        let name = keyName.count == 1 ? keyName.uppercased() : keyName.prefix(1).uppercased() + keyName.dropFirst()
        return caps + [name == "Escape" ? "Esc" : name]
    }

    /// The spec string `parse` reads back, e.g. "ctrl+opt+space".
    public var spec: String {
        var parts: [String] = []
        if modifiers & Hotkey.control != 0 { parts.append("ctrl") }
        if modifiers & Hotkey.option != 0 { parts.append("opt") }
        if modifiers & Hotkey.shift != 0 { parts.append("shift") }
        if modifiers & Hotkey.command != 0 { parts.append("cmd") }
        return (parts + [keyName]).joined(separator: "+")
    }

    /// The canonical name for a virtual key code, if the spec format knows it.
    public static func keyName(forKeyCode code: UInt32) -> String? {
        canonicalKeyNames[code]
    }

    static let canonicalKeyNames: [UInt32: String] = {
        let aliases: Set<String> = ["enter", "esc"]
        var map: [UInt32: String] = [:]
        for (name, code) in keyCodes where !aliases.contains(name) { map[code] = name }
        return map
    }()

    static let modifierNames: [String: UInt32] = [
        "ctrl": control, "control": control, "ctl": control, "⌃": control,
        "opt": option, "option": option, "alt": option, "⌥": option,
        "shift": shift, "⇧": shift,
        "cmd": command, "command": command, "⌘": command,
    ]

    // ANSI virtual key codes (kVK_* in Carbon's Events.h).
    static let keyCodes: [String: UInt32] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19,
        "7": 0x1A, "8": 0x1C, "0": 0x1D, "o": 0x1F, "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25,
        "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E,
        "return": 0x24, "enter": 0x24, "tab": 0x30, "space": 0x31, "escape": 0x35, "esc": 0x35,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61,
        "f7": 0x62, "f8": 0x64, "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
        "f13": 0x69, "f14": 0x6B, "f15": 0x71, "f16": 0x6A, "f17": 0x40, "f18": 0x4F, "f19": 0x50,
        "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E, "delete": 0x33,
    ]
}

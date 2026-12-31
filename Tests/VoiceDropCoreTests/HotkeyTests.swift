import Testing
@testable import VoiceDropCore

@Suite struct HotkeyTests {
    @Test func parsesDefault() throws {
        let h = try Hotkey.parse("ctrl+opt+space")
        #expect(h.keyCode == 0x31)
        #expect(h.modifiers == Hotkey.control | Hotkey.option)
        #expect(h.display == "⌃⌥Space")
        #expect(Hotkey.default == h)
    }

    @Test func ignoresCaseAndSpacesAndAcceptsAliases() throws {
        let h = try Hotkey.parse(" Control + Alt + Space ")
        #expect(h == Hotkey.default)
    }

    @Test func parsesLettersFunctionKeysAndCommandShift() throws {
        let k = try Hotkey.parse("cmd+shift+k")
        #expect(k.keyCode == 0x28)
        #expect(k.modifiers == Hotkey.command | Hotkey.shift)
        #expect(k.display == "⇧⌘K")

        let f5 = try Hotkey.parse("opt+f5")
        #expect(f5.keyCode == 0x60)
        #expect(f5.display == "⌥F5")
    }

    @Test(arguments: [
        ("", Hotkey.ParseError.empty),
        ("space", .noModifier),
        ("ctrl+opt", .missingKey),
        ("ctrl++space", .missingKey),
        ("ctrl+opt+", .missingKey),
        ("hyper+space", .unknownModifier("hyper")),
        ("ctrl+opt+banana", .unknownKey("banana")),
        ("ctrl+a+b", .multipleKeys),
    ])
    func rejectsBadSpecs(spec: String, expected: Hotkey.ParseError) {
        #expect(throws: expected) { try Hotkey.parse(spec) }
    }

    @Test func keyCapsForTheDefault() {
        #expect(Hotkey.default.keyCaps(keyLabel: nil) == ["⌃", "⌥", "Space"])
    }

    @Test func keyCapsUseTheLayoutLabel() throws {
        let h = try Hotkey.parse("cmd+y")
        #expect(h.keyCaps(keyLabel: "z") == ["⌘", "Z"])
    }

    @Test func keyCapsModifierOrder() throws {
        let h = try Hotkey.parse("cmd+shift+ctrl+k")
        #expect(h.keyCaps(keyLabel: nil) == ["⌃", "⇧", "⌘", "K"])
    }

    @Test func keyCapsForNamedKeys() throws {
        #expect(try Hotkey.parse("shift+f5").keyCaps(keyLabel: nil) == ["⇧", "F5"])
        #expect(try Hotkey.parse("ctrl+escape").keyCaps(keyLabel: nil) == ["⌃", "Esc"])
        #expect(try Hotkey.parse("ctrl+esc").keyCaps(keyLabel: nil) == ["⌃", "Esc"])
    }

    @Test func displayMatchesCapsJoined() {
        #expect(Hotkey.default.display(keyLabel: nil) == Hotkey.default.keyCaps(keyLabel: nil).joined())
    }
}

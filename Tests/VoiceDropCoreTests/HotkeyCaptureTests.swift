import Testing
@testable import VoiceDropCore

@Suite struct HotkeyCaptureTests {
    let cmd = HotkeyCapture.cocoaCommand
    let ctrl = HotkeyCapture.cocoaControl
    let opt = HotkeyCapture.cocoaOption
    let shift = HotkeyCapture.cocoaShift
    let capsLock: UInt = 1 << 16
    let function: UInt = 1 << 23

    @Test func ctrlOptVBecomesSpecAndDisplay() throws {
        let h = try HotkeyCapture.hotkey(keyCode: 0x09, cocoaModifiers: ctrl | opt).get()
        #expect(h.spec == "ctrl+opt+v")
        #expect(h.display == "⌃⌥V")
    }

    @Test func specRoundTripsThroughParse() throws {
        let h = try HotkeyCapture.hotkey(keyCode: 0x31, cocoaModifiers: ctrl | opt | shift | cmd).get()
        #expect(h.spec == "ctrl+opt+shift+cmd+space")
        #expect(try Hotkey.parse(h.spec) == h)
        #expect(Hotkey.default.spec == "ctrl+opt+space")
        #expect(try Hotkey.parse("cmd+o").spec == "cmd+o")
    }

    @Test func aliasesComeOutCanonical() throws {
        #expect(try HotkeyCapture.hotkey(keyCode: 0x24, cocoaModifiers: cmd).get().spec == "cmd+return")
        #expect(try HotkeyCapture.hotkey(keyCode: 0x35, cocoaModifiers: ctrl).get().spec == "ctrl+escape")
    }

    @Test func capsLockAndFnAreIgnored() throws {
        let h = try HotkeyCapture.hotkey(keyCode: 0x60, cocoaModifiers: opt | capsLock | function).get()
        #expect(h.spec == "opt+f5")
    }

    @Test(arguments: [UInt(0), UInt(1 << 17), UInt((1 << 17) | (1 << 16))])
    func needsCmdCtrlOrOpt(flags: UInt) {
        #expect(HotkeyCapture.hotkey(keyCode: 0x09, cocoaModifiers: flags) == .failure(.needsModifier))
    }

    @Test(arguments: [
        (UInt16(0x0C), "⌘Q"), (0x30, "⌘Tab"), (0x31, "⌘Space"), (0x0D, "⌘W"),
    ])
    func refusesSystemShortcuts(keyCode: UInt16, display: String) {
        let r = HotkeyCapture.hotkey(keyCode: keyCode, cocoaModifiers: HotkeyCapture.cocoaCommand)
        #expect(r == .failure(.systemShortcut(display)))
    }

    @Test func systemShortcutWithExtraModifierIsFine() throws {
        // Only the exact combinations on the list are refused.
        #expect(try HotkeyCapture.hotkey(keyCode: 0x0C, cocoaModifiers: opt | cmd).get().spec == "opt+cmd+q")
    }

    @Test func unknownKeyIsRefused() {
        // 0x2B is the comma key, which the spec format doesn't name.
        #expect(HotkeyCapture.hotkey(keyCode: 0x2B, cocoaModifiers: cmd) == .failure(.unsupportedKey))
    }

    @Test func hintsAreGerman() {
        #expect(HotkeyCapture.Refusal.needsModifier.hint == "Mindestens ⌘, ⌃ oder ⌥ dazunehmen.")
        #expect(HotkeyCapture.Refusal.systemShortcut("⌘Q").hint == "⌘Q gehört dem System. Bitte ein anderes.")
    }

    @Test func layoutLabelReplacesKeyName() throws {
        // On a German layout the US "y" position carries a Z.
        let h = try HotkeyCapture.hotkey(keyCode: 0x10, cocoaModifiers: ctrl).get()
        #expect(h.spec == "ctrl+y")
        #expect(h.display(keyLabel: "z") == "⌃Z")
        #expect(h.display(keyLabel: nil) == "⌃Y")
    }
}

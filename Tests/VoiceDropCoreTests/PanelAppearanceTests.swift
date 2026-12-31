import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct PanelAppearanceTests {
    @Test func defaultIsOpaqueLook() {
        #expect(PanelAppearance.transparency(stored: nil) == 0)
        #expect(PanelAppearance.opacity(transparency: 0) == 1)
    }

    @Test func storedValueIsUsed() {
        #expect(PanelAppearance.transparency(stored: 0.3) == 0.3)
        #expect(PanelAppearance.transparency(stored: NSNumber(value: 0.5)) == 0.5)
    }

    @Test func clampedToTheAllowedRange() {
        #expect(PanelAppearance.transparency(stored: -1.0) == 0)
        #expect(PanelAppearance.transparency(stored: 5.0) == PanelAppearance.maxTransparency)
        #expect(PanelAppearance.transparency(stored: Double.nan) == 0)
        #expect(PanelAppearance.transparency(stored: Double.infinity) == 0)
    }

    @Test func nonNumbersAreIgnored() {
        #expect(PanelAppearance.transparency(stored: "0.4") == 0)
        #expect(PanelAppearance.transparency(stored: true) == 0)
        #expect(PanelAppearance.transparency(stored: NSNull()) == 0)
    }

    @Test func opacityIsTheRest() {
        #expect(abs(PanelAppearance.opacity(transparency: 0.25) - 0.75) < 1e-9)
        #expect(PanelAppearance.opacity(transparency: PanelAppearance.maxTransparency) >= 0.3)
    }
}

@Suite struct PanelMicStartTests {
    @Test func absentMeansRecordOnOpen() {
        #expect(PanelMic.initialLocked(pushToTalk: nil) == true)
    }

    @Test func onlyAnExplicitPushToTalkTurnsItOff() {
        #expect(PanelMic.initialLocked(pushToTalk: true) == false)
        #expect(PanelMic.initialLocked(pushToTalk: NSNumber(value: true)) == false)
        #expect(PanelMic.initialLocked(pushToTalk: false) == true)
    }

    @Test func junkMeansRecordOnOpen() {
        #expect(PanelMic.initialLocked(pushToTalk: "yes") == true)
        #expect(PanelMic.initialLocked(pushToTalk: 1) == true)
        #expect(PanelMic.initialLocked(pushToTalk: NSNull()) == true)
    }

    @Test func theOldLockKeyIsNotTheNewOne() {
        // `micLocked = 0` was stored by the old lock toggle; it must not switch recording on open off.
        #expect(PanelMic.defaultsKey != "micLocked")
    }

    @Test func aFreshPanelRecordsAtOnce() {
        let mic = PanelMic(locked: PanelMic.initialLocked(pushToTalk: nil))
        #expect(mic.onOpen() == .start)
    }
}

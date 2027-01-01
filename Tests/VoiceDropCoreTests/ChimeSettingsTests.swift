import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct ChimeSettingsTests {
    @Test func onByDefault() {
        #expect(ChimeSettings.isEnabled(stored: nil))
        #expect(ChimeSettings.isEnabled(stored: NSNumber(value: 0)))  // a stray 0 is not a Bool
        #expect(ChimeSettings.isEnabled(stored: "no"))
        #expect(!ChimeSettings.isEnabled(stored: false))
        #expect(ChimeSettings.isEnabled(stored: true))
    }

    @Test func soundsFallBackToTheDefaults() {
        #expect(ChimeSettings.startSound(stored: nil) == "Tink")
        #expect(ChimeSettings.endSound(stored: nil) == "Pop")
        #expect(ChimeSettings.startSound(stored: "Glass") == "Glass")
        #expect(ChimeSettings.startSound(stored: "../../evil") == "Tink")
        #expect(ChimeSettings.endSound(stored: 3) == "Pop")
    }

    @Test func theDefaultsAreInTheList() {
        #expect(ChimeSettings.sounds.contains(ChimeSettings.defaultStartSound))
        #expect(ChimeSettings.sounds.contains(ChimeSettings.defaultEndSound))
    }

    @Test func volumeIsClamped() {
        #expect(ChimeSettings.volume(stored: nil) == 0.5)
        #expect(ChimeSettings.volume(stored: 0.8) == 0.8)
        #expect(ChimeSettings.volume(stored: 3.0) == 1)
        #expect(ChimeSettings.volume(stored: 0.0) == ChimeSettings.minimumVolume)
        #expect(ChimeSettings.volume(stored: Double.nan) == 0.5)
        #expect(ChimeSettings.volume(stored: true) == 0.5)
        #expect(ChimeSettings.volume(stored: "laut") == 0.5)
    }
}

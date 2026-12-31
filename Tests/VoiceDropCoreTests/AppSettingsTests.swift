import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct AppSettingsTests {
    @Test func iconShownByDefault() {
        #expect(MenuBarIconSetting.isShown(stored: nil) == true)
    }

    @Test func iconStoredBool() {
        #expect(MenuBarIconSetting.isShown(stored: false) == false)
        #expect(MenuBarIconSetting.isShown(stored: true) == true)
    }

    @Test func iconNonBoolFallsBackToShown() {
        #expect(MenuBarIconSetting.isShown(stored: "no") == true)
        #expect(MenuBarIconSetting.isShown(stored: 0) == true)
        #expect(MenuBarIconSetting.isShown(stored: NSNull()) == true)
    }

    @Test func launchPillOnlyWhenHiddenAndOrcaDown() {
        #expect(LaunchNotice.pill(status: .notRunning, iconShown: false) == "Orca läuft nicht")
        #expect(LaunchNotice.pill(status: .notFound, iconShown: false) == "Orca nicht gefunden")
        #expect(LaunchNotice.pill(status: .running, iconShown: false) == nil)
        #expect(LaunchNotice.pill(status: .notRunning, iconShown: true) == nil)
    }
}

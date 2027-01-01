import CoreGraphics
import Testing
@testable import VoiceDropCore

struct PopoverPlacementTests {
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let external = PopoverPlacement.Screen(frame: CGRect(x: 1512, y: -200, width: 3360, height: 1890), menuBarHeight: 25)
    let button = CGRect(x: 1200, y: 949, width: 24, height: 33)  // 312 from the right, in a notched bar

    @Test func keepsTheButtonOnTheClickedScreen() {
        let same = PopoverPlacement.Screen(frame: laptop, menuBarHeight: 33)
        #expect(PopoverPlacement.anchor(button: button, buttonScreen: laptop, clickScreen: same) == button)
    }

    @Test func keepsTheButtonWhenTheClickScreenIsUnknown() {
        #expect(PopoverPlacement.anchor(button: button, buttonScreen: laptop, clickScreen: nil) == button)
        #expect(PopoverPlacement.anchor(button: button, buttonScreen: nil, clickScreen: external) == button)
    }

    @Test func movesToTheClickedScreenKeepingTheDistanceToTheRightEdge() {
        let anchor = PopoverPlacement.anchor(button: button, buttonScreen: laptop, clickScreen: external)
        #expect(anchor.minX == external.frame.maxX - 312)
        #expect(anchor.width == 24)
    }

    @Test func spansTheClickedScreensMenuBar() {
        let anchor = PopoverPlacement.anchor(button: button, buttonScreen: laptop, clickScreen: external)
        #expect(anchor.maxY == external.frame.maxY)
        #expect(anchor.minY == external.frame.maxY - 25)
    }

    @Test func usesTheButtonHeightWhenTheMenuBarIsHidden() {
        let hidden = PopoverPlacement.Screen(frame: external.frame, menuBarHeight: 0)
        let anchor = PopoverPlacement.anchor(button: button, buttonScreen: laptop, clickScreen: hidden)
        #expect(anchor.height == 33)
        #expect(anchor.maxY == hidden.frame.maxY)
    }

    @Test func staysInsideANarrowClickedScreen() {
        let narrow = PopoverPlacement.Screen(frame: CGRect(x: -800, y: 0, width: 800, height: 600), menuBarHeight: 25)
        let farLeft = CGRect(x: 200, y: 949, width: 24, height: 33)  // 1312 from the right
        let anchor = PopoverPlacement.anchor(button: farLeft, buttonScreen: laptop, clickScreen: narrow)
        #expect(anchor.minX == narrow.frame.minX)
    }
}

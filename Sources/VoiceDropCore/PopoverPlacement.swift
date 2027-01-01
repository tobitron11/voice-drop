import CoreGraphics

/// Where the popover has to point to. With several displays every screen shows
/// the menu bar, but the status item's window can still sit on another screen
/// than the one that was clicked; a popover anchored to it then opens there.
public enum PopoverPlacement {
    /// A display: its full frame and the height of its menu bar
    /// (`frame.maxY - visibleFrame.maxY`; 0 when the bar is hidden).
    public struct Screen: Equatable, Sendable {
        public var frame: CGRect
        public var menuBarHeight: CGFloat
        public init(frame: CGRect, menuBarHeight: CGFloat) {
            self.frame = frame
            self.menuBarHeight = menuBarHeight
        }
    }

    /// The anchor rect in screen coordinates: the button's own frame when it
    /// is on the clicked screen (or the click screen is unknown), otherwise the
    /// same spot on the clicked screen's menu bar. Status items are laid out
    /// from the right edge, so the distance to it is kept; the rect spans that
    /// screen's menu bar, whose height can differ (a notched display).
    public static func anchor(button: CGRect, buttonScreen: CGRect?, clickScreen: Screen?) -> CGRect {
        guard let clickScreen, let buttonScreen, clickScreen.frame != buttonScreen else { return button }
        let target = clickScreen.frame
        let fromRight = buttonScreen.maxX - button.minX
        let x = min(max(target.maxX - fromRight, target.minX), target.maxX - button.width)
        let height = clickScreen.menuBarHeight > 0 ? clickScreen.menuBarHeight : button.height
        return CGRect(x: x, y: target.maxY - height, width: button.width, height: height)
    }
}

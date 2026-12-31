import Foundation

/// How see-through the quick-entry panel's background is. Only the
/// background fades; text and controls stay sharp.
public enum PanelAppearance {
    /// `panelTransparency` in defaults: 0 (today's look) ... `maxTransparency`.
    public static let defaultsKey = "panelTransparency"
    /// Beyond this the text is hard to read on a busy background.
    public static let maxTransparency = 0.7

    /// The stored value, clamped. Anything that is not a plain number (a
    /// string, a Bool, NaN) means 0.
    public static func transparency(stored: Any?) -> Double {
        guard let number = stored as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return 0 }
        let value = number.doubleValue
        guard value.isFinite else { return 0 }
        return min(max(value, 0), maxTransparency)
    }

    /// The alpha of the background for a transparency.
    public static func opacity(transparency: Double) -> Double { 1 - transparency }
}

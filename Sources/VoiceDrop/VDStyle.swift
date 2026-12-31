import AppKit
import SwiftUI

/// Design tokens of the dark-glass look, for AppKit (NSColor) and SwiftUI (Color) alike.
enum VDStyle {
    private static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha
        )
    }

    // MARK: Colors (NSColor)

    static let gradientStops: [NSColor] = [hex(0x59C7FF), hex(0x7A6BFF), hex(0xFF6FA8)]
    static let accent = hex(0x7B82FF)
    static let recording = hex(0xFF5A4F)
    static let micGradient: [NSColor] = [hex(0xFF6A5F), hex(0xFF3D6E)]
    static let ok = hex(0x46D38A)
    static let warning = hex(0xF5A524)
    static let text = NSColor.white.withAlphaComponent(0.95)
    static let secondary = NSColor.white.withAlphaComponent(0.56)
    static let faint = NSColor.white.withAlphaComponent(0.32)
    static let glassTint = NSColor(srgbRed: 26 / 255, green: 26 / 255, blue: 32 / 255, alpha: 0.80)
    /// The settings window: solid, the same tone as the glass, so the whole
    /// window looks one piece (a large glass window reads as patchy).
    static let windowBackground = NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 34 / 255, alpha: 1)
    static let sidebarBackground = NSColor(srgbRed: 23 / 255, green: 23 / 255, blue: 28 / 255, alpha: 1)
    static let line = NSColor.white.withAlphaComponent(0.09)
    static let card = NSColor.white.withAlphaComponent(0.06)
    static let control = NSColor.white.withAlphaComponent(0.10)

    // MARK: Radii

    static let panelRadius: CGFloat = 20
    static let popoverRadius: CGFloat = 16
    static let cardRadius: CGFloat = 14
    static let rowRadius: CGFloat = 11
    /// A pill's corner radius is half its height.
    static func pillRadius(height: CGFloat) -> CGFloat { height / 2 }

    // MARK: Colors (SwiftUI)

    static var swiftUIAccent: Color { Color(nsColor: accent) }
    static var swiftUIOk: Color { Color(nsColor: ok) }
    static var swiftUIWarning: Color { Color(nsColor: warning) }
    static var swiftUIRecording: Color { Color(nsColor: recording) }
    static var swiftUIText: Color { Color(nsColor: text) }
    static var swiftUISecondary: Color { Color(nsColor: secondary) }
    static var swiftUIFaint: Color { Color(nsColor: faint) }
    static var swiftUICard: Color { Color(nsColor: card) }
    static var swiftUIControl: Color { Color(nsColor: control) }
    static var swiftUILine: Color { Color(nsColor: line) }
    static var swiftUIGradient: [Color] { gradientStops.map { Color(nsColor: $0) } }

    /// Forces the dark appearance on one of our own windows.
    @MainActor static func makeDark(_ window: NSWindow) {
        window.appearance = NSAppearance(named: .darkAqua)
    }
}

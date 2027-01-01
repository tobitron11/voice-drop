import SwiftUI

/// Whether the pointer is over one control. `@State` is a macro and does not
/// compile here, so hover lives in a tiny observable object instead.
final class HoverState: ObservableObject {
    @Published var on = false
}

/// A faint white wash while the pointer is over the control. The one place
/// that implements hover; every button, row and menu label uses it.
private struct HoverHighlight: ViewModifier {
    let radius: CGFloat
    let strength: Double
    @StateObject private var hover = HoverState()

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: radius)
                    .fill(Color.white.opacity(hover.on ? strength : 0))
                    .allowsHitTesting(false))
            .onHover { hover.on = $0 }
    }
}

extension View {
    /// Hover highlight for controls that are not a `Button` (menu labels).
    func hoverHighlight(radius: CGFloat = 8, strength: Double = 0.07) -> some View {
        modifier(HoverHighlight(radius: radius, strength: strength))
    }
}

/// Plain button look with the shared hover highlight and a dip while pressed.
struct HoverButtonStyle: ButtonStyle {
    var radius: CGFloat = 8
    var strength: Double = 0.07

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .hoverHighlight(radius: radius, strength: strength)
    }
}

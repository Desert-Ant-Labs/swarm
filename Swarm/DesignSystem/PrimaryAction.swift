import SwiftUI

extension View {
    /// The one action a screen's content leads with, not a toolbar's, whose buttons keep the
    /// system's own style: an accent capsule with `onAccent` text. The system's
    /// prominent styles draw white text, which on the light accent of dark mode is about 2:1.
    func primaryAction() -> some View {
        modifier(PrimaryAction())
    }
}

/// Disabled, the capsule loses its accent fill, so the text takes the system's disabled color
/// instead of `onAccent`, which would be dark on dark glass.
private struct PrimaryAction: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .foregroundStyle(isEnabled ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.secondary))
    }
}

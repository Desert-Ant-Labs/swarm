import SwiftUI

extension View {
    /// Copies `text` on tap, with a brief "Copied" in the corner. `hint` says what a tap copies.
    func copiesOnTap(_ text: String, hint: LocalizedStringKey = "Copies the code") -> some View {
        modifier(CopiesOnTap(text: text, hint: hint))
    }
}

private struct CopiesOnTap: ViewModifier {
    let text: String
    let hint: LocalizedStringKey
    @State private var copied = false

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .onTapGesture {
                Pasteboard.string = text.trimmingTrailingNewlines
                Haptics.selection()
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    copied = false
                }
            }
            .overlay(alignment: .topTrailing) {
                if copied {
                    CopiedBadge()
                        .padding(Space.xs)
                        .transition(.opacity)
                }
            }
            .animation(Motion.gentle, value: copied)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(hint)
    }
}

/// The small "Copied" that confirms a copy.
struct CopiedBadge: View {
    var body: some View {
        Label("Copied", systemImage: "checkmark")
            .font(.footnote.weight(.medium))
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xxs + 2)
            .glassEffect(in: .capsule)
    }
}

extension String {
    /// Without the closing newline, so a pasted command doesn't run by itself.
    var trimmingTrailingNewlines: String {
        var t = self
        while t.hasSuffix("\n") { t.removeLast() }
        return t
    }
}

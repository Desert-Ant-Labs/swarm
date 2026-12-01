import SwiftUI

/// The one action a card asks for: full width on the accent, dimmed while pressed.
struct PrimaryCardButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .font(ChatStyle.font(.subheadline, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, ChatStyle.space(Space.sm))
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                .foregroundStyle(Theme.onAccent)
        }
        .buttonStyle(.plain)
    }
}

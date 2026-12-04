import SwiftUI

/// A "2 need you" pill floating over the bottom of the session list, so the rows never move when
/// it comes and goes; tapping scrolls to the first session that needs you.
struct AttentionPill: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Circle().fill(Theme.attention).frame(width: Space.s, height: Space.s)
                Text(count == 1 ? "1 needs you" : "\(count) need you")
                    .contentTransition(.numericText())
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.attention)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s - Space.xxs)
            .background(Theme.attention.opacity(0.1), in: Capsule())
            .background(Theme.sidebar, in: Capsule())
            .overlay { Capsule().strokeBorder(Theme.attention.opacity(0.2), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .hoverEffect(.highlight)
        #endif
        .animation(Motion.quick, value: count)
    }
}

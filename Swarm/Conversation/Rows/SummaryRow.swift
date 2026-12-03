import SwiftUI
import MarkdownUI

/// Folded text, one quiet line until opened: the summary a continued session starts from, or a skill's instructions.
struct SummaryRow: View {
    let text: String
    var title = "Continued from an earlier conversation"
    var symbol = "text.line.first.and.arrowtriangle.forward"
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: symbol)
                        .font(.system(size: ChatStyle.size(12.5), weight: .regular))
                        .frame(width: Size.stepIcon)
                    Text(title)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(ChatStyle.font(.caption2, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .font(.system(size: ChatStyle.bodySize - 3))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Markdown(text)
                    .markdownTheme(.chat)
            .markdownCodeSyntaxHighlighter(.swarm)
                    .textSelection(.enabled).selectableTextTint()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, ChatStyle.space(Space.xl) + ChatStyle.space(Space.xxs))
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
    }
}

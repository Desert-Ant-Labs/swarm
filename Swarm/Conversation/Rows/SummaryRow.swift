import SwiftUI
import MarkdownUI

/// Folded text, one quiet line until opened: the summary a continued session starts from, or a skill's instructions.
struct SummaryRow: View {
    let text: String
    var title = "Continued from an earlier conversation"
    var symbol = "text.line.first.and.arrowtriangle.forward"
    /// Open, in the reply's own color: a message from another agent is written to be read,
    /// unlike a summary or a skill's instructions.
    var prominent = false
    /// Across the thread between faint lines, like the unread line: where an agent compacted its
    /// context, and what came before it is the summary underneath.
    var divider = false
    @State private var open: Bool
    @Environment(\.displayScale) private var scale

    init(text: String, title: String = "Continued from an earlier conversation",
         symbol: String = "text.line.first.and.arrowtriangle.forward", prominent: Bool = false, divider: Bool = false) {
        self.text = text
        self.title = title
        self.symbol = symbol
        self.prominent = prominent
        self.divider = divider
        _open = State(initialValue: false)
    }

    /// A summary's row: a continued session's, or a titled one as a compaction's divider.
    static func of(_ text: String, title: String?) -> SummaryRow {
        guard let title else { return SummaryRow(text: text) }
        let symbol = title == TranscriptThread.earlierTitle ? "clock.arrow.circlepath" : "arrow.down.right.and.arrow.up.left"
        return SummaryRow(text: text, title: title, symbol: symbol, divider: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            if divider { dividerLabel } else { label }
            if open { opened }
        }
    }

    private var dividerLabel: some View {
        Button {
            withAnimation(Motion.quick) { open.toggle() }
        } label: {
            HStack(spacing: ChatStyle.space(Space.s)) {
                line
                // The title takes its width first; the lines get what's left.
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: symbol)
                    Text(title).lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(ChatStyle.font(.caption2, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .layoutPriority(1)
                line
            }
            .font(ChatStyle.font(.caption, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.vertical, ChatStyle.space(Space.xs))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(open ? "Hides the summary" : "Shows the summary")
    }

    private var line: some View { Color.primary.opacity(0.16).frame(height: 1 / scale) }

    private var label: some View {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: symbol)
                        .font(ChatStyle.font(12.5, weight: .regular))
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    Text(title)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(ChatStyle.font(.caption2, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .font(ChatStyle.font(14))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
    }

    private var opened: some View {
                Markdown(MarkdownDepth.bounded(text))
                    .markdownTheme(.chat)
                    .markdownCodeSyntaxHighlighter(.swarm)
                    #if os(macOS)
                    .textSelection(.enabled).selectableTextTint()
                    #endif
                    .foregroundStyle(prominent ? .primary : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, divider ? 0 : ChatStyle.space(Space.xl) + ChatStyle.space(Space.xxs))
                    .transition(.opacity.combined(with: .offset(y: -4)))
    }

    /// First non-empty line, without Markdown markers, for a collapsed row's label.
    nonisolated static func preview(of text: String, fallback: String = "Thought") -> String {
        ToolCall.thoughtPreview(text, fallback: fallback)
    }
}

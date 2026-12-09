import SwiftUI
import MarkdownUI

/// Folded text, one quiet line until opened: a thought, the summary a continued session starts from, or a skill's instructions.
struct SummaryRow: View {
    let text: String
    var title = "Continued from an earlier conversation"
    /// Shown in place of `title` while open, when `title` is a preview of `text`.
    var openTitle: String? = nil
    var symbol = "text.line.first.and.arrowtriangle.forward"
    /// Open, in the reply's own color: a message from another agent is written to be read,
    /// unlike a summary or a skill's instructions.
    var prominent = false
    @State private var open: Bool

    init(text: String, title: String = "Continued from an earlier conversation", openTitle: String? = nil,
         symbol: String = "text.line.first.and.arrowtriangle.forward", prominent: Bool = false) {
        self.text = text
        self.title = title
        self.openTitle = openTitle
        self.symbol = symbol
        self.prominent = prominent
        _open = State(initialValue: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: symbol)
                        .font(ChatStyle.font(12.5, weight: .regular))
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    Text(open ? (openTitle ?? title) : title)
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

            if open {
                Markdown(text)
                    .markdownTheme(.chat)
                    .markdownCodeSyntaxHighlighter(.swarm)
                    .textSelection(.enabled).selectableTextTint()
                    .foregroundStyle(prominent ? .primary : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, ChatStyle.space(Space.xl) + ChatStyle.space(Space.xxs))
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
    }

    /// First non-empty line, without Markdown markers, for a collapsed row's label.
    static func preview(of text: String, fallback: String = "Thought") -> String {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "#>-*".contains(first) {
                let rest = line.dropFirst()
                if first == "#", rest.first == "#" || rest.first == " " {
                    line = rest.trimmingCharacters(in: .whitespaces)
                } else if first != "#", rest.first == " " {
                    line = rest.trimmingCharacters(in: .whitespaces)
                } else {
                    break
                }
            }
            for mark in ["**", "__", "`"] { line = line.replacingOccurrences(of: mark, with: "") }
            line = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !line.isEmpty { return line }
        }
        return fallback
    }
}

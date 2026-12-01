import SwiftUI
import MarkdownUI

struct AssistantText: View {
    let text: String
    let conversation: Conversation
    @Environment(\.findWord) private var findWord

    var body: some View {
        let images = MediaItem.paths(in: text).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Markdown(findWord.map { FindMarks.mark(markdown: FileLinks.linkify(text), $0) } ?? FileLinks.linkify(text))
                .markdownTheme(.chat)
                .markdownTextStyle(\.strikethrough) {
                    if findWord != nil { BackgroundColor(FindMarks.color) } else { StrikethroughStyle(.single) }
                }
                .markdownCodeSyntaxHighlighter(.swarm)
                .textSelection(.enabled).selectableTextTint()
            if !images.isEmpty {
                ImageStrip(paths: images, direction: .received, host: conversation.host,
                           onReply: { conversation.replyWith = ReplyMaterial(kind: .image($0, ext: $1, markUp: $2)) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

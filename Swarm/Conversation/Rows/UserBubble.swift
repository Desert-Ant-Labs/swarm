import SwiftUI

/// One of your messages: its images on their own, right-aligned above the bubble with its text.
struct UserBubble: View {
    let text: String
    var images: [Data] = []
    var host: Host? = nil

    var body: some View {
        let paths = MediaItem.paths(in: text)
        let words = MessageBody.withoutPaths(text, paths)
        let media = images.enumerated().map { MediaItem(id: "pasted-\($0.offset)-\($0.element.count)", direction: .sent, source: .inline($0.element)) }
            + paths.map { MediaItem(id: $0, direction: .sent, source: .file($0)) }
        VStack(alignment: .trailing, spacing: ChatStyle.space(Space.s)) {
            if !media.isEmpty {
                ImageStrip(items: media, direction: .sent, host: host)
            }
            if !words.isEmpty {
                MessageBody(text: words, host: host)
                    .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
                    .padding(.vertical, ChatStyle.space(Space.sm))
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: ChatStyle.bubbleRadius - ChatStyle.space(Space.xs), style: .continuous))
            }
        }
        .frame(maxWidth: Size.userBubbleMaxWidth, alignment: .trailing)
        .padding(.leading, ChatStyle.space(Space.xxl))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.vertical, ChatStyle.space(Space.xs))
    }
}

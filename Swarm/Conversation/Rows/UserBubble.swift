import SwiftUI

/// One of your messages: its images on their own, right-aligned above the bubble with its text.
struct UserBubble: View {
    let text: String
    var images: [Data] = []
    var host: Host? = nil
    /// Splits the words into typed text and pasted blocks, the way the agent records pastes.
    var segments: (String) -> [MessageSegment] = { MessageSegment.parse($0) }

    var body: some View {
        let paths = MediaItem.paths(in: text)
        let words = MessageBody.withoutPaths(text, paths)
        let media = ThreadMedia.user(text: text, images: images)
        VStack(alignment: .trailing, spacing: ChatStyle.space(Space.s)) {
            if !media.isEmpty {
                ImageStrip(items: media, direction: .sent, host: host)
            }
            if !words.isEmpty {
                MessageBody(segments: segments(words))
                    .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
                    .padding(.vertical, ChatStyle.space(Space.sm))
                    .background(Theme.surface, in: .rounded(ChatStyle.bubbleRadius - ChatStyle.space(Space.xs)))
            }
        }
        .frame(maxWidth: ChatStyle.space(Size.userBubbleMaxWidth), alignment: .trailing)
        .padding(.leading, ChatStyle.space(Space.xxl))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.vertical, ChatStyle.space(Space.xs))
    }
}

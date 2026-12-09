import SwiftUI

/// One block of the conversation, with what a long-press offers for it.
struct ThreadRow: View {
    @Environment(AppModel.self) private var model
    let block: ChatBlock
    let conversation: Conversation
    /// Images you sent, by path, so an agent reading one doesn't show it a second time.
    let sent: Set<String>

    var body: some View {
        switch block.content {
        case .user(let text, let images):
            UserBubble(text: text, images: images, host: conversation.host, segments: conversation.segments)
                .menu { MessageCopy.items(text) + [pinAction(text)] + unreadAction }
        case .assistant(let text):
            AssistantText(text: text, conversation: conversation)
                .menu {
                    MessageCopy.items(text) + [
                        MenuAction("Quote in Reply", symbol: "text.quote") {
                            conversation.replyWith = ReplyMaterial(kind: .quote(text))
                        },
                        pinAction(text),
                    ] + unreadAction
                }
        case .thinking(let text):
            SummaryRow(text: text, title: SummaryRow.preview(of: text), openTitle: "Thought", symbol: "brain")
                .menu { MessageCopy.items(text) }
        case .tools(let calls):
            let images = ThreadMedia.tools(calls, sent: sent)
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                StepsRow(calls: calls)
                if !images.isEmpty {
                    ImageStrip(items: images, direction: .received, host: conversation.host,
                               onReply: { conversation.replyWith = ReplyMaterial(kind: .image($0, ext: $1, markUp: $2)) })
                }
            }
        case .answers(let call):
            AnswersRow(questions: call.questions)
                .menu { MessageCopy.items(AnswersRow.text(call.questions)) }
        case .event(let text): EventLine(text: text)
        case .summary(let text):
            SummaryRow(text: text)
                .menu { MessageCopy.items(text) }
        case .skill(let name, let text):
            SummaryRow(text: text, title: "Skill: \(name)", symbol: "book.pages")
                .menu { MessageCopy.items(text) }
        case .report(let text, let from):
            SummaryRow(text: text, title: from.map { "Message from \($0)" } ?? "Report from an agent",
                       symbol: from == nil ? "person.2" : "bubble.left.and.text.bubble.right", prominent: true)
                .menu { MessageCopy.items(text) }
        }
    }

    /// Marks the session unread from this message on: it shows unread in the list, and opened
    /// again, the unread line starts here.
    private var unreadAction: [MenuAction] {
        guard let date = block.date else { return [] }
        let id = conversation.session.id
        return [MenuAction("Mark as Unread", symbol: "envelope.badge") {
            model.sessions.markUnread(id, from: date)
            Haptics.selection()
        }]
    }

    /// Pins or unpins the message, with where it came from.
    private func pinAction(_ text: String) -> MenuAction {
        let id = block.id
        if model.pins.isPinned(message: id) {
            return MenuAction("Unpin", symbol: "pin.slash") { model.pins.unpin(message: id) }
        }
        return MenuAction("Pin", symbol: "pin") {
            let session = conversation.session
            model.pins.pin(text, source: .init(session: session.name, host: session.host, folder: session.path,
                                               conversation: conversation.conversationID, message: id))
            Haptics.selection()
        }
    }
}

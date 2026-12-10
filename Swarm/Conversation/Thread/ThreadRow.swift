import SwiftUI

/// One block of the conversation, with what a long-press or right-click offers for it.
struct ThreadRow: View, Equatable {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    let block: ChatBlock
    let conversation: Conversation
    /// Images you sent, by path, so an agent reading one doesn't show it a second time.
    let sent: Set<String>
    let isPinned: Bool
    var isSelecting = false
    var onSelect: (() -> Void)? = nil

    nonisolated static func == (a: ThreadRow, b: ThreadRow) -> Bool {
        a.block == b.block && a.conversation === b.conversation && a.isPinned == b.isPinned
            && a.isSelecting == b.isSelecting
            && (a.needsSent(a.block) ? a.sent == b.sent : true)
    }

    private nonisolated func needsSent(_ block: ChatBlock) -> Bool {
        if case .tools = block.content { true } else { false }
    }

    var body: some View {
        switch block.content {
        case .user(let text, let images):
            UserBubble(text: text, images: images, host: conversation.host, segments: conversation.segments)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text, copyables: block.copyables) + [pinAction(text)] + unreadAction + selectAction
                }
        case .assistant(let text):
            AssistantText(text: text, linkified: block.linkified ?? text, images: block.assistantImages, conversation: conversation)
                .equatable()
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text, copyables: block.copyables) + [
                        MenuAction("Quote in Reply", symbol: "text.quote") {
                            conversation.replyWith = ReplyMaterial(kind: .quote(text))
                        },
                        pinAction(text),
                    ] + unreadAction + selectAction
                }
        case .tools(let calls):
            let images = ThreadMedia.tools(calls, sent: sent)
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                StepsRow(calls: calls)
                if !images.isEmpty {
                    ImageStrip(items: images, direction: .received, host: conversation.host,
                               onReply: { conversation.replyWith = ReplyMaterial(kind: .image($0, ext: $1, markUp: $2)) })
                }
            }
            .menu {
                guard !isSelecting else { return [] }
                return selectAction
            }
        case .answers(let call):
            AnswersRow(questions: call.questions)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(AnswersRow.text(call.questions)) + selectAction
                }
        case .event(let text): EventLine(text: text)
        case .summary(let text):
            SummaryRow(text: text)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text, copyables: block.copyables) + selectAction
                }
        case .skill(let name, let text):
            SummaryRow(text: text, title: "Skill: \(name)", symbol: "book.pages")
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text, copyables: block.copyables) + selectAction
                }
        case .report(let text, let from):
            SummaryRow(text: text, title: from.map { "Message from \($0)" } ?? "Report from an agent",
                       symbol: from == nil ? "person.2" : "bubble.left.and.text.bubble.right", prominent: true)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text, copyables: block.copyables) + selectAction
                }
        }
    }

    private func copyItems(_ text: String, copyables: [FileLinks.Copyable]? = nil) -> [MenuAction] {
        MessageCopy.items(text, copyables: copyables) {
            if let png = ThreadExport.png(for: [block], host: conversation.host,
                                          segments: conversation.segments, colorScheme: colorScheme) {
                Pasteboard.setImage(png, ext: "png")
            }
        }
    }

    private var selectAction: [MenuAction] {
        guard let onSelect else { return [] }
        return [MenuAction("Select…", symbol: "checkmark.circle", action: onSelect)]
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
        if isPinned {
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

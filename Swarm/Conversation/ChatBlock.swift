import Foundation

/// A row of the conversation; consecutive tool calls fold into one "steps" block.
struct ChatBlock: Identifiable {
    enum Content { case user(String, [Data]), assistant(String), tools([ToolCall]), answers(ToolCall), event(String), summary(String), skill(String, String), report(String) }
    let id: String
    let content: Content
    /// When its first item was recorded.
    var date: Date? = nil

    /// The words a search looks through, lowercased: messages, replies and each step's summary and detail.
    /// Built once with the block, since Find ran it for every block on every keystroke.
    let searchText: String

    init(id: String, content: Content, date: Date? = nil) {
        self.id = id
        self.content = content
        self.date = date
        searchText = Self.searchText(of: content).lowercased()
    }

    private static func searchText(of content: Content) -> String {
        switch content {
        case .user(let t, _), .assistant(let t), .event(let t), .summary(let t), .report(let t): t
        case .skill(let name, let t): name + "\n" + t
        case .tools(let calls): calls.map { [$0.summary, $0.detail, $0.result ?? ""].joined(separator: "\n") }.joined(separator: "\n")
        case .answers(let call): call.questions.map { [$0.header, $0.text, $0.answer ?? ""].joined(separator: "\n") }.joined(separator: "\n")
        }
    }

    /// A message or reply, the kinds the unread count counts.
    var isMessage: Bool {
        switch content { case .user, .assistant: true; default: false }
    }

    /// The conversation's items grouped, a run of tool calls becoming one block.
    static func group(_ items: [ChatItem]) -> [ChatBlock] { group(items[...]).map(\.block) }

    /// Items grouped from where a block starts, each block with the index of its first item.
    /// Starting at a block's first item gives the same blocks as grouping from the top, which
    /// lets the conversation regroup only its end as items arrive.
    static func group(_ items: ArraySlice<ChatItem>) -> [(block: ChatBlock, start: Int)] {
        var out: [(block: ChatBlock, start: Int)] = []
        var run: [ToolCall] = []
        var runID = ""
        var runDate: Date?
        var runStart = 0
        func flush() {
            if !run.isEmpty { out.append((ChatBlock(id: runID, content: .tools(run), date: runDate), runStart)) }
            run = []
        }
        for (index, item) in zip(items.indices, items) {
            let date = item.date
            func add(_ content: Content) { flush(); out.append((ChatBlock(id: item.id, content: content, date: date), index)) }
            switch item.kind {
            case .tool(let call) where !call.questions.isEmpty:
                // Answered questions read as their own row; open ones show as the question card.
                flush()
                if call.result != nil { out.append((ChatBlock(id: item.id, content: .answers(call), date: date), index)) }
            case .tool(let call):
                if run.isEmpty { runID = item.id; runDate = date; runStart = index }
                run.append(call)
            case .user(let t, let images): add(.user(t, images))
            case .assistant(let t): add(.assistant(t))
            case .event(let t): add(.event(t))
            case .summary(let t): add(.summary(t))
            case .skill(let name, let t): add(.skill(name, t))
            case .report(let t): add(.report(t))
            }
        }
        flush()
        return out
    }
}

import Foundation

/// A row of the conversation; consecutive tool calls fold into one "steps" block.
struct ChatBlock: Identifiable {
    enum Content { case user(String, [Data]), assistant(String), tools([ToolCall]), answers(ToolCall), event(String), summary(String), skill(String, String), report(String) }
    let id: String
    let content: Content
    /// When its first item was recorded.
    var date: Date? = nil

    /// The words a search looks through: messages, replies and each step's summary and detail.
    var searchText: String {
        switch content {
        case .user(let t, _), .assistant(let t), .event(let t), .summary(let t), .report(let t): t
        case .skill(let name, let t): name + "\n" + t
        case .tools(let calls): calls.map { [$0.summary, $0.detail, $0.result ?? ""].joined(separator: "\n") }.joined(separator: "\n")
        case .answers(let call): call.questions.map { [$0.header, $0.text, $0.answer ?? ""].joined(separator: "\n") }.joined(separator: "\n")
        }
    }

    /// The conversation's items grouped, a run of tool calls becoming one block.
    static func group(_ items: [ChatItem]) -> [ChatBlock] {
        var out: [ChatBlock] = []
        var run: [ToolCall] = []
        var runID = ""
        var runDate: Date?
        func flush() {
            if !run.isEmpty { out.append(ChatBlock(id: runID, content: .tools(run), date: runDate)) }
            run = []
        }
        for item in items {
            let date = item.date
            switch item.kind {
            case .tool(let call) where !call.questions.isEmpty:
                // Answered questions read as their own row; open ones show as the question card.
                flush()
                if call.result != nil { out.append(ChatBlock(id: item.id, content: .answers(call), date: date)) }
            case .tool(let call):
                if run.isEmpty { runID = item.id; runDate = date }
                run.append(call)
            case .user(let t, let images): flush(); out.append(ChatBlock(id: item.id, content: .user(t, images), date: date))
            case .assistant(let t): flush(); out.append(ChatBlock(id: item.id, content: .assistant(t), date: date))
            case .event(let t): flush(); out.append(ChatBlock(id: item.id, content: .event(t), date: date))
            case .summary(let t): flush(); out.append(ChatBlock(id: item.id, content: .summary(t), date: date))
            case .skill(let name, let t): flush(); out.append(ChatBlock(id: item.id, content: .skill(name, t), date: date))
            case .report(let t): flush(); out.append(ChatBlock(id: item.id, content: .report(t), date: date))
            }
        }
        flush()
        return out
    }
}

import Foundation

/// What a Desert Ant chat's state file (`~/.cache/desert-ant/status/<pid>.json`) says that a push
/// needs. The chat has no hooks, so `swarm-push --watch` reads the files it already writes.
public struct AntStatus: Equatable, Sendable {
    public var state: String
    public var working: Bool
    /// The conversation's file, missing until the chat has one.
    public var transcript: String?
    /// The approval or choice waiting, and what tells it from the next one.
    public var question: String?
    public var questionID: String?

    public init(state: String, working: Bool, transcript: String? = nil, question: String? = nil, questionID: String? = nil) {
        self.state = state
        self.working = working
        self.transcript = transcript
        self.question = question
        self.questionID = questionID
    }

    public static func parse(_ data: Data) -> AntStatus? {
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              d["schema"] as? Int == 1, let state = d["state"] as? String else { return nil }
        let prompt = d["prompt"] as? [String: Any]
        var question = prompt?["question"] as? String
        if let q = question, q.hasPrefix("? ") { question = String(q.dropFirst(2)) }
        return AntStatus(state: state, working: d["working"] as? Bool ?? false,
                         transcript: (d["transcriptPath"] ?? d["transcript"]) as? String,
                         question: question, questionID: prompt?["callId"] as? String ?? question)
    }

    public var isAsking: Bool { state == "awaiting_approval" }
}

/// How a chat's last turn ended, from the end of its conversation file.
public struct AntTurn: Equatable, Sendable {
    /// The `turn_end` line's id.
    public var id: String
    /// "done", "stopped", "repetition", "error" or "length".
    public var reason: String
    public var error: String?
    public var reply: String?
    /// The reply's own line, where a tap on the push opens the conversation.
    public var replyID: String?

    public static func last(transcriptTail data: Data) -> AntTurn? {
        var turn: AntTurn?
        var reply: (text: String, id: String?)?
        for line in data.split(separator: 0x0A) {
            // Most lines are pieces of a reply as it's written: skipped without reading their JSON.
            let text = String(decoding: line, as: UTF8.self)
            guard ["\"user\"", "\"assistant\"", "\"turn_end\""].contains(where: text.contains),
                  let d = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            switch d["type"] as? String {
            case "user": reply = nil
            case "assistant":
                if let words = d["text"] as? String, words.contains(where: { !$0.isWhitespace }) { reply = (words, d["id"] as? String) }
            case "turn_end":
                guard let id = d["id"] as? String else { continue }
                turn = AntTurn(id: id, reason: d["stopReason"] as? String ?? "done", error: d["error"] as? String,
                               reply: reply?.text, replyID: reply?.id)
                reply = nil
            default: break
            }
        }
        return turn
    }

    /// What the push says.
    public var body: String {
        switch reason {
        case "repetition": return "Stopped: the model kept repeating itself."
        case "error":
            let why = PushText.oneLine(error ?? "", limit: 160)
            return why.isEmpty ? "Stopped with an error." : "Stopped with an error: \(why)"
        default: return reply.flatMap(PushText.plain) ?? "Desert Ant replied."
        }
    }
}

/// What changed in a chat since the last look.
public enum AntNews: Equatable, Sendable {
    /// It went on, which cancels a finished push still waiting.
    case moved
    case asks(String)
    case finished(AntTurn)
}

/// What's known of one chat between two looks.
public struct AntWatch: Sendable {
    private var seen = false
    private var working = false
    private var asked: String?
    private var transcript: String?
    private var ended: String?

    public init() {}

    /// The news since the last look. The first look is where watching starts: what's there
    /// already is no news. `turn` reads the conversation's last turn, only when it's needed.
    public mutating func look(_ status: AntStatus, turn: () -> AntTurn?) -> AntNews? {
        let first = !seen, wasAsking = asked != nil, wasWorking = working
        seen = true
        // Another chat opened in the same window, by `/sessions`: its last turn is an old one.
        let switched = transcript != nil && status.transcript != nil && status.transcript != transcript
        transcript = status.transcript ?? transcript
        if first || switched { ended = turn()?.id }

        working = status.working && !status.isAsking
        if status.isAsking {
            let id = status.questionID ?? ""
            defer { asked = id }
            return first || asked == id ? nil : .asks(status.question ?? "")
        }
        asked = nil
        if working { return first || wasWorking ? nil : .moved }
        if !first, !switched, let last = turn(), last.id != ended {
            ended = last.id
            // Stopped by hand: whoever did that knows.
            return last.reason == "stopped" ? .moved : .finished(last)
        }
        return wasAsking ? .moved : nil
    }
}

/// Finds the tmux session a process runs in, for one that isn't the caller.
public enum PaneOwner {
    /// Follows `pid` up to a pane's process. `parents` is `ps`'s "pid ppid" lines, `panes` tmux's
    /// "pane_pid session name" lines.
    public static func session(of pid: Int32, parents: String, panes: String) -> String? {
        var parent: [Int32: Int32] = [:]
        for line in parents.split(separator: "\n") {
            let f = line.split(separator: " ")
            if f.count >= 2, let p = Int32(f[0]), let pp = Int32(f[1]) { parent[p] = pp }
        }
        var names: [Int32: String] = [:]
        for line in panes.split(separator: "\n") {
            guard let space = line.firstIndex(of: " "), let p = Int32(line[..<space]) else { continue }
            names[p] = String(line[line.index(after: space)...])
        }
        var at = pid
        for _ in 0..<16 where at > 1 {
            if let name = names[at] { return name }
            guard let up = parent[at] else { return nil }
            at = up
        }
        return nil
    }
}

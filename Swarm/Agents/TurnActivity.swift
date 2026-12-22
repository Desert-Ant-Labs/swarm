import Foundation

/// What an agent is doing right now, for the row under its thread while it works: read from
/// the end of the thread, which every agent records step by step, and from the status line
/// its screen shows, which only some print.
struct TurnActivity: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Between steps, or reasoning: nothing recorded yet says what comes next.
        case thinking
        /// A step that has no result yet.
        case step(ToolCall.Category)
        /// A reply being written.
        case writing
    }

    /// A thought whole, and its end for a short look, with whether there's more before it.
    struct Thought: Equatable, Sendable {
        var full: String
        var latest: String
        var cut = false
    }

    /// What goes under the title: the command a step runs.
    enum Detail: Equatable, Sendable {
        case command(String)
    }

    var phase: Phase
    /// "Thinking", "Running the kernel eval suite", "Reading main.swift".
    var title: String
    var detail: Detail?
    /// The turn's newest thought, whole and as its end: what the agent is working toward,
    /// while it thinks and while the steps that thought led to run.
    var thought: Thought?
    /// When this phase began: the step's call, or the last thing the agent recorded.
    var since: Date?
    /// When the turn began: the message it answers.
    var turnStart: Date?
    /// Steps taken this turn, the running one included.
    var steps = 0
    /// "2.7k tokens", from the agent's status line.
    var tokens: String?
    /// The title is what the agent's status line names, such as "Reading prompt": it may
    /// take minutes with nothing to show, so the row waits longer before it calls it quiet.
    var named = false

    var isStep: Bool { if case .step = phase { true } else { false } }

    /// How long the agent may go without a token, a step or any output while it thinks or
    /// writes before the row says nothing new came. A running step can take any time.
    static let quietAfter: TimeInterval = 45
    /// The same while the status line names what the agent does, such as a model reading a
    /// long prompt, which shows nothing until it's done.
    static let quietAfterNamed: TimeInterval = 300

    /// The activity at the end of `blocks`, read back to the message the turn answers. `sentAt`
    /// is when a message the agent works on was sent, while its transcript doesn't have it yet,
    /// such as a Desert Ant chat compacting first: the turn starts there, with nothing done yet,
    /// rather than going on from the one before.
    static func make(blocks: [ChatBlock], status: String?, sentAt: Date? = nil, oneWord: Bool = false) -> TurnActivity {
        let start = blocks.lastIndex { if case .user = $0.content { true } else { false } }
        if let sentAt, sentAt > (start.flatMap { blocks[$0].date } ?? .distantPast) {
            var activity = TurnActivity(phase: .thinking, title: "Thinking")
            activity.turnStart = sentAt
            activity.since = sentAt
            activity.tokens = status.flatMap(Self.tokens)
            return named(activity, by: status, oneWord: oneWord)
        }
        let turn = blocks[((start.map { $0 + 1 }) ?? max(blocks.count - 40, 0))...]
        var activity = TurnActivity(phase: .thinking, title: "Thinking")
        activity.turnStart = start.flatMap { blocks[$0].date }
        activity.since = turn.last.flatMap(Self.end) ?? activity.turnStart
        activity.tokens = status.flatMap(Self.tokens)
        let calls = turn.flatMap { block -> [ToolCall] in
            if case .tools(let calls) = block.content { calls } else { [] }
        }
        // Counting needs the turn's start; a turn older than the thread's loaded tail has none.
        if start != nil { activity.steps = calls.filter { $0.category != .thinking }.count }
        if let newest = calls.last(where: { $0.category == .thinking && !$0.detail.isEmpty }), let latest = Self.latest(of: newest.detail) {
            activity.thought = Thought(full: newest.detail.trimmingCharacters(in: .whitespacesAndNewlines), latest: latest.text, cut: latest.cut)
        }
        guard let last = turn.last else { return named(activity, by: status, oneWord: oneWord) }
        switch last.content {
        case .tools(let calls):
            guard let call = calls.last else { break }
            if call.category == .thinking {
                activity.since = call.finishedAt ?? last.date
            } else if call.result == nil {
                activity.phase = .step(call.category)
                activity.title = Self.ongoing(call)
                activity.detail = Self.command(of: call)
                activity.since = call.startedAt ?? last.date
            } else {
                activity.since = call.finishedAt ?? call.startedAt ?? last.date
            }
        case .assistant:
            activity.phase = .writing
            activity.title = "Writing"
            activity.since = last.date
        default:
            break
        }
        return named(activity, by: status, oneWord: oneWord)
    }

    /// Titled by the step the status line names, while nothing recorded says what's going on:
    /// agy names the step it takes before its transcript records it, and Desert Ant the prompt
    /// it reads before its first token.
    private static func named(_ activity: TurnActivity, by status: String?, oneWord: Bool) -> TurnActivity {
        guard activity.phase == .thinking, let action = status.flatMap({ Self.action(in: $0, oneWord: oneWord) }) else { return activity }
        var named = activity
        named.title = action
        named.named = true
        return named
    }

    /// The step in words as it runs: "Running the tests", or a plain name for a step whose
    /// summary is its command line.
    static func ongoing(_ call: ToolCall) -> String {
        let summary = call.summary.trimmingCharacters(in: .whitespaces)
        if call.category == .command, summary.isEmpty || summary == firstLine(call.detail) { return "Running a command" }
        if let words = StepWords.ongoing(summary) { return words }
        switch call.category {
        case .command: return summary
        case .read: return "Reading"
        case .edit: return "Editing"
        case .search: return "Searching"
        case .web: return "Looking it up"
        case .agent: return summary.isEmpty ? "Running an agent" : summary
        case .plan: return "Updating the plan"
        case .question: return "Asking you"
        case .thinking: return "Thinking"
        case .other: return summary.isEmpty ? "Using a tool" : "Using \(summary)"
        }
    }

    /// The command a running step runs, shown under its title, unless the title is it.
    private static func command(of call: ToolCall) -> Detail? {
        guard call.category == .command else { return nil }
        let line = firstLine(call.detail)
        return line.isEmpty ? nil : .command(line)
    }

    /// The end of a thought for a short look: what the agent thinks now, as the thought grows.
    /// Whole paragraphs from the last while they fit in `limit`, or the last paragraph's
    /// closing sentences when it's too long alone. Paragraphs end in a line break rather than
    /// a blank line, so a few lines hold more. `cut` says there's more before it to open.
    static func latest(of thought: String, limit: Int = 480) -> (text: String, cut: Bool)? {
        let paragraphs = paragraphs(of: thought)
        guard let last = paragraphs.last else { return nil }
        let kept = Array(fitting(Array(paragraphs.reversed()), in: limit, gap: 1).reversed())
        if !kept.isEmpty { return (kept.joined(separator: "\n"), kept.count < paragraphs.count) }
        var sentences: [String] = []
        var start = last.startIndex
        for end in sentenceEnds(in: last) {
            sentences.append(last[start..<end.lowerBound] + last[end].trimmingCharacters(in: .whitespaces))
            start = end.upperBound
        }
        if start < last.endIndex { sentences.append(String(last[start...])) }
        let closing = Array(fitting(Array(sentences.reversed()), in: limit, gap: 1).reversed())
        return (closing.isEmpty ? String(last.suffix(limit)) : closing.joined(separator: " "), true)
    }

    /// A thought's paragraphs, each on one line: its lines join, except a list item and a
    /// heading, which keep their own line; a heading reads in bold, since the row shows
    /// inline Markdown only.
    nonisolated static func paragraphs(of thought: String) -> [String] {
        thought.components(separatedBy: "\n\n").map { paragraph in
            paragraph.split(separator: "\n")
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                .filter { !$0.isEmpty }
                .map { line in line.wholeMatch(of: #/#{1,6} +(.+)/#).map { (text: "**\($0.output.1)**", own: true) } ?? (text: line, own: false) }
                .reduce(into: (text: "", afterHeading: false)) { joined, line in
                    let ownLine = line.own || joined.afterHeading || line.text.contains(Self.listItem)
                    joined.text += joined.text.isEmpty ? line.text : (ownLine ? "\n" : " ") + line.text
                    joined.afterHeading = line.own
                }
                .text
        }
        .filter { !$0.isEmpty }
    }

    /// The start of a list item: "- ", "* ", "• ", "1. " or "1) ".
    nonisolated(unsafe) static let listItem = #/^(?:[-*•]|\d+[.)]) /#

    /// Where sentences end in `text`: a ".", "!" or "?" with any closing quote, bracket or
    /// Markdown mark after it, then a space or the end. A list number ("1."), an initial and
    /// a common abbreviation ("e.g.") end none.
    nonisolated static func sentenceEnds(in text: String) -> [Range<String.Index>] {
        text.matches(of: #/[.!?]["')\]*_`]*(?:\s+|$)/#).map(\.range).filter { end in
            guard text[end].first == "." else { return true }
            let word = text[..<end.lowerBound].split(whereSeparator: \.isWhitespace).last ?? ""
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: "*_`(\"'"))
            guard bare.count > 1, !bare.allSatisfy(\.isNumber) else { return false }
            return !abbreviations.contains(bare.lowercased())
        }
    }

    private static let abbreviations: Set = ["e.g", "i.e", "etc", "vs", "cf", "approx", "incl", "mr", "ms", "dr", "no", "fig"]

    /// The most pieces from the start that fit in `limit` together, each set apart by `gap`.
    private static func fitting(_ pieces: [String], in limit: Int, gap: Int) -> [String] {
        var kept: [String] = []
        var length = 0
        for piece in pieces {
            guard length + piece.count + (kept.isEmpty ? 0 : gap) <= limit else { break }
            length += piece.count + (kept.isEmpty ? 0 : gap)
            kept.append(piece)
        }
        return kept
    }

    /// The step a status line names, as agy's "Reading file…" or "Running command… 19s": two
    /// words or more before the ellipsis, the first a verb in -ing. Claude's one-word spinner
    /// ("Flummoxing…") and plain "Thinking…" name none. With `oneWord`, for an agent whose
    /// one word names a phase, such as Desert Ant's "Scouting…", one word is enough.
    static func action(in status: String, oneWord: Bool = false) -> String? {
        let head = status.components(separatedBy: "…").first ?? ""
        let words = head.split(whereSeparator: \.isWhitespace)
        guard words.count >= (oneWord ? 1 : 2), words.count <= 5, let verb = words.first, verb.hasSuffix("ing"),
              verb.first?.isUppercase == true, !["Thinking", "Generating", "Working"].contains(String(verb)) else { return nil }
        return words.joined(separator: " ")
    }

    /// How far a step with a known end has come, 0 to 1, from the percentage after its
    /// words in a status line: 0.51 for "Downloading Muse Glimmer 1.5… 51% · 8.3GB of 16.2GB".
    static func fraction(in status: String) -> Double? {
        guard let after = status.split(separator: "…", maxSplits: 1).dropFirst().first,
              let match = after.firstMatch(of: #/(?:^|\s)(\d{1,3})%/#), let percent = Double(match.output.1) else { return nil }
        return min(percent, 100) / 100
    }

    /// What a status line with a percentage says after its words: "51% · 8.3GB of 16.2GB".
    static func progressDetail(in status: String) -> String? {
        guard fraction(in: status) != nil, let after = status.split(separator: "…", maxSplits: 1).dropFirst().first else { return nil }
        return after.trimmingCharacters(in: .whitespaces)
    }

    /// "2.7k tokens" in a status line such as "Hatching… 42s · ↓ 2.7k tokens" or
    /// "Thinking… (4s, 241 tokens)".
    static func tokens(in status: String) -> String? {
        guard let match = status.firstMatch(of: #/([\d.,]+k?)\s*tokens/#) else { return nil }
        return "\(match.output.1) tokens"
    }

    /// What in a status line shows the agent moving: everything but the time it counts, so a
    /// spinner ticking seconds isn't news, and tokens arriving are.
    static func progress(in status: String?) -> String {
        guard let status else { return "" }
        return status.replacing(#/\b\d+(?:\.\d+)?[hms]\b/#, with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "36s", "1m 12s", "1h 4m".
    nonisolated static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(Int(seconds), 0)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }

    private static func end(of block: ChatBlock) -> Date? {
        if case .tools(let calls) = block.content, let call = calls.last { return call.finishedAt ?? call.startedAt ?? block.date }
        return block.date
    }

    private static func firstLine(_ s: String) -> String {
        (s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
    }
}

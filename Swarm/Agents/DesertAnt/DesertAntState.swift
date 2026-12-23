import Foundation

/// The state a `da chat` keeps in `~/.cache/desert-ant/status/<pid>.json` from v1.1.7: what it
/// does now, its model and an approval waiting, so Swarm needn't read them off its screen.
/// Older chats keep none, and their screen is read as before.
struct DesertAntState: Decodable, Equatable, Sendable {
    static let schema = 1
    static let folder = "$HOME/.cache/desert-ant/status"

    struct Tool: Decodable, Equatable, Sendable {
        var callId: String
        var name: String
        var summary: String?
    }

    struct Option: Decodable, Equatable, Sendable {
        var key: String
        var label: String
    }

    struct DiffLine: Decodable, Equatable, Sendable {
        /// "+", "-", " ", or "gap" where lines are left out.
        var op: String
        var line: Int?
        var text: String?
    }

    struct Prompt: Decodable, Equatable, Sendable {
        var kind: String
        var callId: String?
        var question: String
        var options: [Option]
        var file: String?
        var context: [String]?
        var diff: [DiffLine]?
    }

    var schema: Int
    var pid: Int
    var state: String
    var working: Bool
    var label: String?
    var detail: String?
    /// How far a download or a model load has come, 0 to 1.
    var progress: Double?
    var tokens: Int?
    var displayName: String?
    var edition: String?
    var queued: [String]?
    /// From v1.2, its settings: the web, editing without asking and for how long, the project's
    /// allowlist, the context size asked for, local tools, and the reply's limits. A missing
    /// `maxTokens` is Auto.
    var webEnabled: Bool?
    var webAlwaysAllow: Bool?
    var autoEdit: Bool?
    var autoEditScope: String?
    var projectAllowRules: [String]?
    var protectedPaths: [String]?
    var mode: String?
    var workspaceKind: String?
    var contextMode: String?
    /// The connected folder, missing while none is.
    var dir: String?
    var maxContextWindow: Int?
    /// From the integration spec: what the CLI supports, such as `direct-locks-write`, and the
    /// folder's locks when it reports `status-locks`.
    var capabilities: [String]?
    var locks: [Lock]?
    var toolsEnabled: Bool?
    var maxTokens: Int?
    var temperature: Double?
    var tool: Tool?
    var prompt: Prompt?
    var notice: String?

    /// The file's text, or nil for one of another schema or none.
    static func parse(_ json: String) -> DesertAntState? {
        guard let state = try? JSONDecoder().decode(DesertAntState.self, from: Data(json.utf8)),
              state.schema == schema else { return nil }
        return state
    }

    /// What the chat does as a status line, the step it names first: "Downloading Muse
    /// Glimmer 1.5… 51% · 8.3GB of 16.2GB", "Reading the prompt…", "Thinking… 412 tokens".
    /// Nil while it waits.
    var status: String? {
        guard isWorking else { return nil }
        let words = { () -> String in
            if let label = label?.trimmingCharacters(in: .whitespaces), !label.isEmpty { return label }
            return state.replacingOccurrences(of: "_", with: " ").capitalized
        }()
        var facts: [String] = []
        let detail = detail?.trimmingCharacters(in: .whitespaces) ?? ""
        if let progress, Self.measured.contains(state), !detail.contains("%") { facts.append("\(Int((min(max(progress, 0), 1) * 100).rounded(.down)))%") }
        if !detail.isEmpty { facts.append(detail) }
        var line = words + "…"
        if !facts.isEmpty { line += " " + facts.joined(separator: " · ") }
        if let tokens, tokens > 0 { line += " \(tokens) tokens" }
        return line
    }

    /// The states whose progress counts: a step with a known end.
    private static let measured: Set = ["downloading", "verifying", "loading_model"]

    /// Working, but not while it waits for an answer, which v1.1.7 also counts as working.
    var isWorking: Bool { working && state != "awaiting_approval" }

    /// The approval or choice waiting, as the card shows it: the file's diff when it has one,
    /// else the lines that say what it asks.
    var agentPrompt: AgentPrompt? {
        guard let prompt, !prompt.options.isEmpty else { return nil }
        // The chat's own words, as its screen has them: "? Append to notes.md (+1 line)", "yes".
        let question = prompt.question.hasPrefix("? ") ? String(prompt.question.dropFirst(2)) : prompt.question
        var card = AgentPrompt(question: question.trimmingCharacters(in: .whitespaces),
                               options: prompt.options.map { AgentPrompt.Option(key: $0.key, label: $0.label.prefix(1).uppercased() + $0.label.dropFirst()) })
        card.isScopedApproval = prompt.kind == "approval" && AgentPrompt.isScoped(prompt.options.map(\.key))
        let unified = (prompt.diff ?? []).compactMap { line -> String? in
            switch line.op {
            case "gap": "..."
            case "+", "-", " ": line.op + (line.text ?? "")
            default: nil
            }
        }
        let changes = DesertAntTranscriptParser.changes(inDiff: unified.joined(separator: "\n"))
        if let file = prompt.file, !changes.isEmpty {
            card.edit = .init(file: file, changes: changes)
        } else if let context = prompt.context, !context.isEmpty {
            card.context = context
        }
        return card
    }

    /// The screen read over this state: what the chat does, its model and an approval come from
    /// the file, the rest, such as the latest words, from the screen.
    func applied(to screen: AgentScreen) -> AgentScreen {
        var next = screen
        next.working = isWorking
        next.status = status
        next.prompt = agentPrompt ?? (state == "awaiting_approval" ? screen.prompt : nil)
        // The file leaves out the warnings over the change, which the screen shows.
        if next.prompt?.warnings.isEmpty == true, let warnings = screen.prompt?.warnings { next.prompt?.warnings = warnings }
        next.queued = queued ?? []
        if let displayName { next.model = displayName }
        if let edition { next.effort = edition }
        next.settings = (next.settings ?? ChatSettings()).updated(with: settings)
        // The thread already says that a loop was stopped, with what to do about it.
        next.notice = isWorking || notice?.contains("repetition loop") == true ? nil : notice
        return next
    }

    /// The settings the file reports. Auto-edit's scope came after its switch: a chat with only
    /// the switch has it on for this chat.
    var settings: ChatSettings {
        var s = ChatSettings()
        s.web = webEnabled
        s.webAlways = webAlwaysAllow
        s.autoEdit = autoEditScope.flatMap(ChatSettings.AutoEdit.init) ?? autoEdit.map { $0 ? .chat : .off }
        s.allowRules = projectAllowRules
        s.contextMode = contextMode.map(ChatSettings.contextMode(reported:))
        s.maxContext = maxContextWindow
        s.protectedPaths = protectedPaths
        s.mode = mode.flatMap(ChatSettings.Mode.init)
        s.workspaceKind = workspaceKind
        s.capabilities = capabilities.map(Set.init)
        s.locks = locks?.map(\.lineLock)
        // From v1.2 (which reports the context mode) the file names the folder whenever one is connected.
        if contextMode != nil { s.hasFolder = dir != nil }
        s.tools = toolsEnabled
        s.replyLimit = maxTokens
        s.temperature = temperature.map(ChatSettings.rounded)
        return s
    }

    /// A lock as the status file lists it, the same as an entry of `locks.json`.
    struct Lock: Decodable, Equatable {
        var id: String
        var relativePath: String
        var startLine: Int
        var endLine: Int?
        var label: String?
        var anchorText: String?
        var lockedText: String?

        var lineLock: LineLock {
            LineLock(id: id, path: relativePath, start: startLine, end: max(startLine, endLine ?? startLine), label: label,
                     anchor: anchorText ?? "", inline: false, text: lockedText.flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    /// The scan's status for a chat by its pid: the state alone, read without a JSON parser.
    static func scanState(pid: String) -> String {
        #"sed -n 's/.*"state" *: *"\([a-z_]*\)".*/\1/p' "\#(folder)/\#(pid).json" 2>/dev/null | head -n 1"#
    }
}

import Foundation

/// What an agent reports about a conversation: model, context fill and plan usage windows.
struct SessionUsage: Equatable {
    struct Limit: Equatable, Identifiable {
        var id: String { key }
        let key: String
        let percent: Int
        let resetsAt: Date?
        /// The window's name as the usage popover shows it. The agent that reports a window of
        /// its own, such as one per model, names it; the common windows name themselves.
        let label: String

        init(key: String, percent: Int, resetsAt: Date?, label: String? = nil) {
            self.key = key
            self.percent = percent
            self.resetsAt = resetsAt
            self.label = label ?? Self.label(of: key)
        }

        private static func label(of key: String) -> String {
            switch key {
            case "five_hour": "5-hour"
            case "seven_day": "Weekly"
            default: key.replacingOccurrences(of: "_", with: " ").capitalized
            }
        }
    }

    let model: String?
    let effort: String?
    let contextPercent: Int?
    /// The context in tokens, "8.8K of 32K", for an agent that counts them.
    var contextTokens: String?
    /// Why the context is smaller than the model allows, such as a Mac's memory capping it.
    var contextNote: String?
    private(set) var limits: [Limit]
    let reportedAt: Date
    /// Billed to an API key rather than the plan: a reply came without plan limits, on a host
    /// where Claude Code can use a key. Missing limits alone don't prove it: Claude Code sometimes leaves them out.
    private(set) var onAPIKey: Bool

    func withLimits(_ limits: [Limit]) -> SessionUsage {
        var copy = self
        copy.limits = limits
        return copy
    }

    func onPlan() -> SessionUsage {
        var copy = self
        copy.onAPIKey = false
        return copy
    }

    /// The window closest to its cap, shown in the usage ring.
    var tightest: Limit? { limits.max { $0.percent < $1.percent } }

    init(model: String?, effort: String?, contextPercent: Int?, limits: [Limit], reportedAt: Date = .now, onAPIKey: Bool) {
        self.model = model
        self.effort = effort
        self.contextPercent = contextPercent
        self.limits = limits
        self.reportedAt = reportedAt
        self.onAPIKey = onAPIKey
    }

    static func == (a: SessionUsage, b: SessionUsage) -> Bool {
        a.model == b.model && a.effort == b.effort && a.contextPercent == b.contextPercent && a.limits == b.limits
            && a.onAPIKey == b.onAPIKey && a.contextTokens == b.contextTokens && a.contextNote == b.contextNote
    }
}

/// What the usage line says when a session bills an API key instead of the agent's plan.
struct APIKeyNote: Sendable {
    /// The warning's tooltip.
    let help: String
    /// The warning read aloud.
    let accessibilityLabel: String
    /// The popover's explanation, with how to move back to the plan.
    let detail: String
}

/// Who the agent is signed in as on a host.
struct AgentAccount: Equatable {
    let email: String
    let plan: String?
    let organization: String?
}

/// A slash command the agent takes: one of its own, or a command or skill of yours
/// on the host.
struct SlashCommand: Identifiable, Hashable, Sendable {
    let name: String
    let detail: String
    /// A word beside a skill's name saying what it's for or where it comes from: Writing,
    /// Coding, Project.
    var tag: String? = nil
    var id: String { name }

    /// "name<TAB>description" lines, as a plugin reads them from the host.
    static func parse(_ out: String) -> [SlashCommand] {
        var seen = Set<String>()
        return out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = parts.first.map(String.init), !name.isEmpty, seen.insert(name).inserted else { return nil }
            return SlashCommand(name: name, detail: parts.count > 1 ? String(parts[1]) : "")
        }
    }

    /// Commands for a draft of a slash and one word: prefix matches, then substring
    /// matches. Empty once the draft names a command in full.
    static func matches(_ draft: String, in all: [SlashCommand], limit: Int = 6) -> [SlashCommand] {
        guard draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) else { return [] }
        let q = draft.dropFirst().lowercased()
        let starts = all.filter { $0.name.lowercased().hasPrefix(q) }
        let contains = q.isEmpty ? [] : all.filter { !$0.name.lowercased().hasPrefix(q) && $0.name.lowercased().contains(q) }
        let found = starts + contains
        if found.count == 1, found[0].name.lowercased() == q { return [] }
        return Array(found.prefix(limit))
    }
}

import Foundation

/// What the conversation shows of the agent's terminal screen.
struct ScreenState: Equatable, Sendable {
    var working = false
    /// What the agent is doing right now, from its spinner ("Reading file…").
    var status: String?
    var prompt: AgentPrompt?
    var signIn: AgentSignIn?
    /// A warning or error printed only to the agent's terminal, such as a quota or rate limit.
    var notice: String?
    /// Another of the agent's conversations waiting on you, off screen.
    var waiting: String?
    /// The agent's suggested next message, shown dim in its empty input box.
    var suggestion: String?
    /// The last lines without blanks and borders, shown when the agent waits on something the
    /// prompt card can't read.
    var tail: [String] = []
    /// Subagents the agent's footer lists as running now.
    var activeAgents: [String] = []
    /// The agent's own count of background tasks.
    var backgroundCount = 0
    /// The lines under the agent's input box.
    var footer: [String] = []
    /// Queued messages shown above the agent's input box.
    var queued: [String] = []
    /// How freely the agent acts, from its footer.
    var mode: AgentMode?
    /// The model and effort from the footer, for agents without a status line.
    var model: String?
    var effort: String?
    /// Whether the agent may use the web; nil when the screen doesn't say.
    var web: Bool?
    var webAlways: Bool?
    var autoEdit: Bool?
    var allowRules: Int?

    /// This screen read over `shown`. A modal menu or permission dialog takes the input box's place,
    /// its border read as the box's, so the footer, queued messages and mode stay as they were before it.
    func shown(over shown: ScreenState) -> ScreenState {
        guard let prompt, !prompt.allowsTyping else { return self }
        var next = self
        next.footer = shown.footer
        next.queued = shown.queued
        next.mode = shown.mode
        next.web = shown.web
        next.webAlways = shown.webAlways
        next.autoEdit = shown.autoEdit
        next.allowRules = shown.allowRules
        return next
    }
}

/// Reads the agent's pane: captures it with styles, since a suggested reply is dim text in the
/// agent's input box, and reads the capture through the agent's plugin off the main actor.
struct ScreenReader: Sendable {
    private enum Limits {
        /// Tall surveys and wrapped subagent approval banners on narrow panes can exceed 60 lines.
        static let linesRead = 80
        static let tailLines = 10
    }

    let host: Host
    let tmux: TmuxCommand
    let agent: any AgentPlugin

    /// Starts the line that carries the agent's state file after the capture: a record
    /// separator, which no screen line holds.
    static let stateMark = "\u{1E}S "

    /// The command that captures the pane, then prints the agent's state file when it keeps
    /// one, which the transcript stream also runs.
    static func captureCommand(_ tmux: TmuxCommand, agent: (any AgentPlugin)?) -> String {
        let capture = tmux.capturePane(styled: true, last: Limits.linesRead)
        guard let state = agent?.stateCommand(tmux) else { return capture }
        return "{ \(capture); }; \(state)"
    }

    /// The screen now, or nil when the capture failed.
    func read() async -> ScreenState? {
        let agent = self.agent
        // A capture only reads the pane, so it may run again. The pool parses off the main actor.
        let capture = RemoteCommand(.line(Self.captureCommand(tmux, agent: agent)), retry: .idempotent) { Self.state(of: $0, agent: agent) }
        return try? await ConnectionPool.shared.run(capture, on: host)
    }

    /// The screen now as the plugin reads it, the input box included, or nil when the capture
    /// failed. For checks made while typing into the box.
    func readAgentScreen() async -> AgentScreen? {
        let agent = self.agent
        let capture = RemoteCommand(.line(Self.captureCommand(tmux, agent: agent)), retry: .idempotent) { out in
            let (lines, state) = Self.split(out)
            return agent.read(screen: lines.map(ScreenText.plain), state: state)
        }
        return try? await ConnectionPool.shared.run(capture, on: host)
    }

    /// A capture, from a read or the stream, read off the main actor: dozens of lines through the
    /// plugin's patterns on every poll.
    func read(_ capture: String) async -> ScreenState {
        let agent = self.agent
        return await Task.detached(priority: .userInitiated) { Self.state(of: capture, agent: agent) }.value
    }

    /// The capture's screen lines, and the agent's state file printed after them.
    static func split(_ capture: String) -> (lines: [String], state: String?) {
        var lines = capture.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let at = lines.lastIndex(where: { $0.hasPrefix(stateMark) }) else { return (lines, nil) }
        let state = String(lines[at].dropFirst(stateMark.count))
        lines.removeSubrange(at...)
        return (lines, state.isEmpty ? nil : state)
    }

    static func state(of capture: String, agent: any AgentPlugin) -> ScreenState {
        let (styled, state) = split(capture)
        let lines = styled.map(ScreenText.plain)
        let screen = agent.read(screen: lines, state: state)
        let tail = lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.unicodeScalars.allSatisfy { "─━│┃╭╮╰╯ ".unicodeScalars.contains($0) } }
            .suffix(Limits.tailLines)
        let status = screen.status?.trimmingCharacters(in: .whitespaces)
        return ScreenState(
            working: screen.working, status: status?.isEmpty == false ? status : nil,
            prompt: screen.prompt, signIn: screen.signIn, notice: screen.notice, waiting: screen.waiting,
            suggestion: agent.suggestion(styled: styled), tail: Array(tail),
            activeAgents: screen.activeAgents, backgroundCount: screen.backgroundCount,
            footer: screen.footer, queued: screen.queued, mode: screen.mode, model: screen.model, effort: screen.effort,
            web: screen.web, webAlways: screen.webAlways, autoEdit: screen.autoEdit, allowRules: screen.allowRules)
    }
}

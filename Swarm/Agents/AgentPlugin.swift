import SwiftUI

/// Which agent: the id every plugin, scan line and cache entry uses.
struct AgentKind: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
}

/// A coding agent: how to spot it in a tmux pane, read its screen and follow its
/// conversation. Everything past spotting is optional.
protocol AgentPlugin: Sendable {
    var kind: AgentKind { get }
    /// The product's name, e.g. "Claude Code".
    var name: String { get }
    /// The name used in a sentence, e.g. "Reply to Claude".
    var shortName: String { get }
    /// The command that starts it, e.g. "claude".
    var command: String { get }
    /// The command that starts it with its conversation named after the session, e.g. `claude -n api`.
    func command(named name: String) -> String
    /// Shell command that installs the agent on macOS or Linux when it isn't on the machine yet.
    var installCommand: String? { get }
    /// The slash command that names the conversation once the agent is up, for an agent with no
    /// flag for it, e.g. `/rename`.
    var renameCommand: String? { get }
    var mark: AgentMark { get }

    /// Whether the pane's foreground process is this agent.
    func matches(process: String) -> Bool
    /// Run on every host in each scan; prints one line per live agent run:
    /// `@A~|~<kind>~|~<pid>~|~<parent pid>~|~<status>~|~<conversation id>~|~<tmux pane, e.g. cli:@4.%4>~|~<name>~|~<title as a JSON string, base64>~|~<ISO date of the last message>`.
    /// Nil for an agent with no registry; then only its process identifies it.
    var scanScript: String? { get }

    /// Reads the screen: working, the latest news, a question waiting.
    func read(screen lines: [String]) -> AgentScreen
    /// The agent's suggested reply, from the screen with its styles (escape codes).
    func suggestion(styled lines: [String]) -> String?
    /// The screen without chrome that changes by itself (input box, status line);
    /// what counts as news.
    func content(of lines: [String]) -> [String]
    /// What the agent is doing, from its registry status and its screen.
    func state(status: String?, screen: AgentScreen) -> AgentState
    /// The keys that pick `option` in the agent's menu.
    func keys(choosing option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String]
    /// The keys that move to and focus a free-text row before typing into it.
    func keysToFocusFreeText(_ option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String]
    /// The choice that sends a form's answers from its review. Nil leaves the form for the
    /// user to submit.
    func submitChoice(inReview prompt: AgentPrompt) -> AgentPrompt.Option?
    /// Lowercased text that is never news, even after the agent quits (a resume hint),
    /// matched anywhere in a line.
    var boilerplate: [String] { get }
    /// The lines under the input box as the app shows them, given the subagents the
    /// transcript has running.
    func footer(_ lines: [String], runningAgents: [BackgroundTask], now: Date) -> [String]

    /// How to follow the agent's conversation, or nil to show only its terminal.
    var transcripts: (any TranscriptSource)? { get }
}

/// An agent's mark: a system symbol or a custom drawing, in the surrounding text color.
struct AgentMark: Sendable {
    private let draw: @Sendable (CGFloat) -> Image

    static func symbol(_ name: String) -> AgentMark { AgentMark { _ in Image(systemName: name) } }
    static func drawn(_ draw: @escaping @Sendable (CGFloat) -> Image) -> AgentMark { AgentMark(draw: draw) }

    func image(size: CGFloat) -> Image { draw(size) }

    func view(size: CGFloat) -> some View { draw(size).font(.system(size: size)) }
}

extension AgentPlugin {
    func command(named name: String) -> String { command }
    var installCommand: String? { nil }
    var renameCommand: String? { nil }

    /// Starts the agent, installing it first when `installIfMissing` is true and the plugin provides
    /// an installer. Adds `~/.local/bin` to PATH so a freshly installed binary launches right away.
    func launchCommand(named name: String, installIfMissing: Bool) -> String {
        let run = command(named: name)
        guard installIfMissing, let install = installCommand else { return run }
        return "export PATH=\"$HOME/.local/bin:$PATH\"; command -v \(shellQuoted(command)) >/dev/null 2>&1 || \(install) && \(run)"
    }
    var scanScript: String? { nil }
    var transcripts: (any TranscriptSource)? { nil }
    var boilerplate: [String] { [] }

    func read(screen lines: [String]) -> AgentScreen {
        AgentScreen(headline: ScreenText.lastProse(lines))
    }
    func suggestion(styled lines: [String]) -> String? { nil }
    func content(of lines: [String]) -> [String] { lines }
    func submitChoice(inReview prompt: AgentPrompt) -> AgentPrompt.Option? { nil }
    func footer(_ lines: [String], runningAgents: [BackgroundTask], now: Date) -> [String] { lines }
    /// Most menus take the choice's number; one without numbers is walked with the arrows.
    func keys(choosing option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String] {
        if option.key.isEmpty || prompt.cursorInField { return prompt.arrowKeys(to: option) }
        return prompt.needsEnter ? [option.key, "Enter"] : [option.key]
    }

    /// In Claude's menus, focusing the free-text row opens the field directly; a number key moves
    /// there except on checkboxes, where arrows move without ticking.
    func keysToFocusFreeText(_ option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String] {
        if prompt.cursorInField { return [] }
        if option.key.isEmpty || prompt.isMultiSelect { return Array(prompt.arrowKeys(to: option).dropLast()) }
        return [option.key]
    }

    func state(status: String?, screen: AgentScreen) -> AgentState {
        if screen.prompt != nil || screen.signIn != nil { return .needsYou }
        if screen.working { return .working }
        return .idle
    }
}

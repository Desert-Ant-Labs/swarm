import Foundation

/// The `swarm` command and the skill that teaches agents to use it, put on each host
/// once per launch: ~/.cache/swarm/bin/swarm, and the skill where Claude, Codex or Pi live.
enum HostKit {
    static func installScript() -> String? {
        guard let command = resource("swarm-command", "sh"), let skill = resource("swarm-skill", "md") else { return nil }
        func put(_ text: String, _ path: String, mode: String) -> String {
            let b64 = Data(text.utf8).base64EncodedString()
            return """
            mkdir -p "$(dirname "\(path)")" && echo \(b64) | base64 -d > "\(path).new" && \
            { cmp -s "\(path).new" "\(path)" && rm -f "\(path).new" || mv "\(path).new" "\(path)"; } && chmod \(mode) "\(path)"
            """
        }
        return """
        umask 077
        \(put(command, "$HOME/.cache/swarm/bin/swarm", mode: "700"))
        [ -d "$HOME/.claude" ] && \(put(skill, "$HOME/.claude/skills/swarm/SKILL.md", mode: "644"))
        { [ -d "$HOME/.codex" ] || [ -d "$HOME/.pi" ]; } && \(put(skill, "$HOME/.agents/skills/swarm/SKILL.md", mode: "644"))
        true
        """
    }

    private static func resource(_ name: String, _ ext: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

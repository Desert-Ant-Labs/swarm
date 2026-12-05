import Foundation
import Citadel

/// Commands agents send the app with `swarm`, such as `swarm open <path>`, read the moment they're
/// written. The command appends a line to ~/.cache/swarm/commands on its host,
/// `time~|~session~|~verb~|~argument` with the session's id less its host, and the app follows that file.
enum HostCommands {
    struct Command: Equatable {
        /// The session the agent runs in.
        let id: String
        let verb: String
        let argument: String
        let at: Double
        /// The line as written, to run each one once.
        let line: String
    }

    /// How old a command can be when the app starts and still run: older ones were for another launch.
    static let window: Double = 30

    /// Follows the file from its last lines, so a reconnect finds what came while it was away.
    /// An empty line every 30 seconds checks the connection is still there: `tail` writes only
    /// when a command comes, so after a dropped connection it waited on, one more each time.
    /// The watch fails when no line, the script's empty ones included, came for two and a half of
    /// its 30 second beats: the connection is checked and the watch starts over.
    static let stream = RemoteStream(script: script, silence: 75)

    private static let script = #"""
    f="$HOME/.cache/swarm/commands"
    umask 077; mkdir -p "$HOME/.cache/swarm" && touch "$f" || exit 1
    trap '' PIPE
    tail -n 50 -F "$f" 2>/dev/null &
    t=$!
    trap 'kill $t 2>/dev/null' EXIT HUP TERM
    while kill -0 $t 2>/dev/null && sleep 30 && echo 2>/dev/null; do :; done
    """#

    nonisolated static func parse(_ line: Substring, host: String) -> Command? {
        let f = line.components(separatedBy: "~|~")
        guard f.count >= 4, let t = Double(f[0]) else { return nil }
        return Command(id: "\(host)/\(f[1])", verb: f[2], argument: f[3...].joined(separator: "~|~"), at: t, line: String(line))
    }

    /// Follows the host's commands until the connection ends, handing each line to `received`.
    static func watch(_ host: Host, received: @MainActor (Command) -> Void) async throws {
        let output = try await ConnectionPool.shared.follow(stream, on: host)
        var pending = ""
        for try await chunk in output {
            guard case .stdout(let buffer) = chunk else { continue }
            pending += String(buffer: buffer)
            while let end = pending.firstIndex(of: "\n") {
                if let command = parse(pending[..<end], host: host.name) { await received(command) }
                pending.removeSubrange(...end)
            }
        }
    }
}

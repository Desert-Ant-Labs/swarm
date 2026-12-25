import Foundation
import Testing
@testable import Swarm

/// Writes the host scripts, exactly as the app sends them, to the folder in `SWARM_SCRIPT_DUMP`,
/// for scripts/linux-check/run.sh to run in Linux containers and on this Mac. Skipped without it.
///
/// Values a script gets from the app at run time, such as a log cursor or a transcript's path,
/// are written as placeholders the runner fills in: `@INO@` and `987654321` for the cursor,
/// `@PATH@` for a file, `123456789` for an offset and `11111` for a size.
struct LinuxScriptDump {
    static let folder = ProcessInfo.processInfo.environment["SWARM_SCRIPT_DUMP"]

    /// A second tmux server, so the scan's `-L` path runs too.
    static let socket = "swarmcheck"

    /// The fake agents' files in the containers, as check.sh writes them.
    static let claudeTranscript = "/home/swarm/.claude/projects/-home-swarm-proj/1111aaaa-0000-4000-8000-000000000001.jsonl"
    static let codexRollout = "/home/swarm/.codex/sessions/2026/12/05/rollout-2026-12-05T10-00-00-2222bbbb-0000-4000-8000-000000000002.jsonl"
    static let piSession = "/home/swarm/.pi/agent/sessions/--home-swarm-proj--/2026-12-05T10-00-00-000Z_3333cccc-0000-4000-8000-000000000003.jsonl"
    static let since = Date(timeIntervalSince1970: 1_000_000_002)

    @Test(.enabled(if: folder != nil)) func dumpsTheHostScripts() throws {
        let dir = URL(fileURLWithPath: Self.folder!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let session = TmuxSession(host: "check", name: "agent", windows: 1, attached: false, activity: .now, created: .now,
                                  command: "sh", path: "/", tail: [])
        var project = session
        project.path = "/home/swarm/proj"
        let placeholderCursor = StateLog.Cursor(inode: "@INO@", end: 987654321)
        let scripts: [String: String] = [
            // Scripts, run as `echo <base64> | base64 -d | sh`.
            "scan.sh": HostScan.script(sockets: [Self.socket], log: .from(nil), cleanup: false),
            "scan-cursor.sh": HostScan.script(sockets: [Self.socket], log: .from(placeholderCursor), cleanup: false),
            "scan-skip.sh": HostScan.script(sockets: [Self.socket], log: .skip, cleanup: false),
            "scan-cleanup.sh": HostScan.script(sockets: [Self.socket], log: .from(nil), cleanup: true),
            "model-location.sh": DesertAntStorage.readScript,
            "model-delete.sh": DesertAntDownloads.deleteScript("qwen3.5-4b"),
            "agy-models.sh": AntigravityTranscripts.modelsScript,
            "stream.sh": HostScan.streamScript(sockets: [Self.socket], log: nil, cleanup: false),
            "commands.sh": HostCommands.stream.script,
            "follow.sh": TranscriptStream.command(following: "@PATH@", from: 123456789,
                                                  screenCommand: ScreenReader.captureCommand(TmuxCommand(session), agent: DesertAntPlugin())).script,
            "claude-locate.sh": ClaudeTranscripts().locateScript(session: session),
            "codex-locate.sh": CodexTranscripts().locateScript(session: project),
            "pi-locate.sh": PiTranscripts().locateScript(session: project),
            // These work out a folder from the path, so they get the containers' own paths.
            "claude-newer.sh": ClaudeTranscripts().newerScript(than: Self.claudeTranscript, since: Self.since) ?? "",
            "codex-newer.sh": CodexTranscripts().newerScript(than: Self.codexRollout, since: Self.since) ?? "",
            "pi-newer.sh": PiTranscripts().newerScript(than: Self.piSession, since: Self.since) ?? "",
            // Lines, run by the login shell as they are.
            "statelog-append.line": StateLog.append(["seen~|~/agent~|~100~|~abc", "hide~|~/loop~|~1~|~200"]).shellLine,
            "statelog-rewrite.line": StateLog.rewrite(["seen~|~/agent~|~300~|~def"], replacing: 2).shellLine,
            "file-whole.line": TranscriptFile.wholeLinesCommand("@PATH@", from: 0, to: 123456789),
            "file-history.line": TranscriptFile.historyCommand("@PATH@", before: 11111, window: 4096),
            "file-recent.line": TranscriptFile.recentEndCommand("@PATH@", window: 4096),
            "file-bytes.line": TranscriptFile.bytesCommand("@PATH@", at: 123456789, length: 11111),
        ]
        for (name, text) in scripts {
            try Data(text.utf8).write(to: dir.appendingPathComponent(name))
        }
    }
}

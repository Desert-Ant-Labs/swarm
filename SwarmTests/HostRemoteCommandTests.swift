import Foundation
import Testing
@testable import Swarm

/// Each remote command declares its own timeout and retry policy, and how it reads its output.
struct HostRemoteCommandTests {
    private static func session(_ name: String = "web") -> TmuxSession {
        TmuxSession(host: "mini", socket: nil, name: name, windows: 1, attached: false, activity: .now, created: .now,
                    command: "zsh", path: "~", tail: [])
    }

    @Test func aScriptGoesAsBase64ThroughSh() throws {
        let script = "echo 'it''s' \"$HOME\"\nexit 0"
        let line = RemoteBody.script(script).shellLine
        #expect(line.hasPrefix("echo "))
        #expect(line.hasSuffix(" | base64 -d | sh"))
        let encoded = try #require(line.split(separator: " ").dropFirst().first)
        let decoded = try #require(Data(base64Encoded: String(encoded)))
        #expect(String(decoding: decoded, as: UTF8.self) == script)
    }

    @Test func aLineGoesAsItIs() {
        #expect(RemoteBody.line("ls -la").shellLine == "ls -la")
    }

    @Test func defaultsAndParsers() {
        let text = RemoteCommand<String>(.line("uname"), retry: .idempotent)
        #expect(text.timeout == RemoteTimeout.standard)
        #expect(text.parse(" out \n") == " out \n")
        let counted = RemoteCommand(.line("ls"), timeout: 3, retry: .unsent) { $0.split(separator: "\n").count }
        #expect(counted.timeout == 3)
        #expect(counted.parse("a\nb\nc") == 3)
    }

    /// Writes never run twice; reads may.
    @Test func writesAreRetriedOnlyWhenUnsent() {
        let tmux = TmuxCommand(Self.session())
        #expect(tmux.kill.retry == .unsent)
        #expect(tmux.rename(to: "api").retry == .unsent)
        #expect(StateLog.append(["seen~|~/web~|~1~|~h"]).retry == .unsent)
        #expect(StateLog.rewrite(["a"], replacing: 10).retry == .unsent)
    }

    @Test func idempotentCommandsMayRetry() {
        #expect(HostScan.command(host: "mini", sockets: [], log: .from(nil)).retry == .idempotent)
        #expect(AccessLine.list.retry == .idempotent)
        #expect(AccessLine.add("ssh-ed25519 AAAA me").retry == .idempotent)
        #expect(AccessLine.remove(blob: "AAAA").retry == .idempotent)
    }

    @Test func timeouts() {
        #expect(HostScan.command(host: "mini", sockets: [], log: .from(nil)).timeout == HostScan.timeout)
        #expect(HostScan.timeout > RemoteTimeout.standard)
        #expect(StateLog.append(["x"]).timeout == RemoteTimeout.short)
        #expect(HostCommands.stream.silence != nil)
    }

    @Test func listParsesKeys() {
        let entries = AccessLine.list.parse("""
        # a comment
        restrict,pty ssh-ed25519 AAAA swarm 2026-12-01 Sam's iPhone
        ssh-rsa BBBB me@laptop
        """)
        #expect(entries.map(\.blob) == ["AAAA", "BBBB"])
        #expect(entries.first?.isSwarm == true)
    }

    @Test func stateLogLinesAreQuoted() {
        guard case .line(let line) = StateLog.append(["it's~|~x"]).body else {
            Issue.record("append should be a shell line")
            return
        }
        #expect(line.contains(shellQuoted("it's~|~x")))
    }

    @Test func killTargetsTheExactSession() {
        guard case .line(let line) = TmuxCommand(Self.session("a b")).kill.body else {
            Issue.record("kill should be a shell line")
            return
        }
        #expect(line.contains("kill-session -t '=a b'"))
    }
}

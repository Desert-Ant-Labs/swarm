import Foundation
import Testing
@testable import Swarm

/// Reads what the host scripts printed in scripts/linux-check/run.sh's containers, and on this Mac,
/// with the app's own parsers. The folder in `SWARM_SCRIPT_RESULTS` holds one folder per system;
/// skipped without it.
struct LinuxScriptResults {
    static let folder = ProcessInfo.processInfo.environment["SWARM_SCRIPT_RESULTS"].map { URL(fileURLWithPath: $0) }

    /// The container systems that ran, each with its fake agents (see check.sh).
    static var linux: [String] {
        guard let folder else { return [] }
        return ["debian", "ubuntu", "alpine"].filter {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent("\($0)/scan-final.out").path)
        }
    }

    private func text(_ system: String, _ name: String) throws -> String {
        try String(contentsOf: Self.folder!.appendingPathComponent("\(system)/\(name)"), encoding: .utf8)
    }

    private func data(_ system: String, _ name: String) throws -> Data {
        try Data(contentsOf: Self.folder!.appendingPathComponent("\(system)/\(name)"))
    }

    @Test(.enabled(if: folder != nil)) func scanFindsSessionsAndAgents() throws {
        #expect(!Self.linux.isEmpty)
        for system in Self.linux {
            let sessions = HostScan.parse(try text(system, "scan-final.out"), host: system)
            let named = Dictionary(sessions.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            #expect(Set(named.keys) == ["agent", "loop", "my work", "codex", "pi", "idle"], "\(system)")
            #expect(named["idle"]?.socket == "swarmcheck", "\(system)")
            #expect(named["loop"]?.busy == true, "\(system): a pane running a loop is busy")
            #expect(named["my work"]?.busy == false, "\(system): a pane at its prompt is idle")
            #expect(named["loop"]?.tail.contains("started") == true, "\(system): the screen comes through")
            if system != "alpine" { #expect(named["agent"]?.branch == "feature", "\(system)") }

            let claude = named["agent"]?.run
            #expect(claude?.kind == AgentKind("claude"), "\(system)")
            #expect(claude?.conversation == "1111aaaa-0000-4000-8000-000000000001", "\(system)")
            #expect(claude?.title == "Fake \"title\"", "\(system)")
            #expect(claude?.lastReply == "Later.", "\(system)")
            #expect(claude?.lastMessage != nil, "\(system)")
            #expect(named["codex"]?.run?.conversation == "2222bbbb-0000-4000-8000-000000000002", "\(system)")
            #expect(named["pi"]?.run?.conversation == "3333cccc-0000-4000-8000-000000000003", "\(system)")
        }
    }

    @Test(.enabled(if: folder != nil)) func stateLogReadsIncrementally() throws {
        for system in Self.linux {
            let whole = StateLog.parse(try text(system, "log-whole.out"), host: system)
            #expect(whole.read?.from == 0 && whole.lines == 2, "\(system)")
            let partial = StateLog.parse(try text(system, "log-partial.out"), host: system)
            #expect(partial.lines == 0 && partial.read?.cursor == whole.read?.cursor, "\(system)")
            let next = StateLog.parse(try text(system, "log-next.out"), host: system)
            #expect(next.lines == 1 && next.read?.from == whole.read?.cursor.end, "\(system)")
            #expect(next.sessions["\(system)//agent"]?.tag.value == .red, "\(system)")
            var folded: StateLog.SharedState?
            _ = StateLog.absorb(whole, into: &folded)
            #expect(StateLog.absorb(next, into: &folded)?.lines == 3, "\(system)")
            #expect(StateLog.parse(try text(system, "log-shrunk.out"), host: system).read?.from == 0, "\(system)")
            let afterFold = StateLog.parse(try text(system, "log-folded.out"), host: system)
            #expect(afterFold.read?.from == 0 && afterFold.read?.cursor.inode != whole.read?.cursor.inode, "\(system)")
        }
    }

    @Test(.enabled(if: folder != nil)) func streamSendsScansAndHeartbeats() throws {
        for system in Self.linux + ["macos"] {
            guard let bytes = try? data(system, "stream.out") else { continue }
            var frames = ScanFrames()
            let items = frames.feed(bytes)
            let scans = items.compactMap { if case .scan(let s) = $0 { s } else { nil } }
            #expect(!scans.isEmpty, "\(system)")
            // A Mac with agents at work changes every few seconds, so only the containers go quiet.
            if system != "macos" { #expect(items.contains(.heartbeat), "\(system)") }
            for scan in scans { #expect(!HostScan.parse(scan, host: system).isEmpty, "\(system)") }
            if system != "macos" {
                #expect(scans.contains { HostScan.parse($0, host: system).contains { $0.name == "late" } }, "\(system): a new session sends a scan")
            }
        }
    }

    @Test(.enabled(if: folder != nil)) func followSendsEveryFrame() throws {
        for system in Self.linux {
            var frames = TranscriptStream.Frames()
            frames.append(try data(system, "follow.out"))
            var all: [TranscriptStream.Frame] = []
            while let f = frames.next() { all.append(f) }
            let size = Int(try text(system, "follow.size").trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
            let transcript = try data(system, "transcript.jsonl")
            guard case .transcript(let at, let first)? = all.first else {
                Issue.record("\(system): no transcript frame first: \(all.prefix(2))"); continue
            }
            #expect(at == 0 && first == transcript.prefix(size), "\(system)")
            let later = all.compactMap { if case .transcript(let at, let d) = $0 { (at, d) } else { nil } }.dropFirst().first
            #expect(later?.0 == UInt64(size), "\(system): the next lines start where the first ended")
            #expect(later.map { String(decoding: $0.1, as: UTF8.self) }?.contains("Later.") == true, "\(system)")
            #expect(later.map { String(decoding: $0.1, as: UTF8.self) }?.contains("half") == false, "\(system): a half-written line waits")
            #expect(all.contains { if case .screen(let s) = $0 { s.contains("$") || s.contains("#") || !s.isEmpty } else { false } }, "\(system)")
            #expect(all.contains(.heartbeat), "\(system)")
            #expect(all.last == .shrank, "\(system)")

            var gone = TranscriptStream.Frames()
            gone.append(try data(system, "follow-gone.out"))
            var last: TranscriptStream.Frame?
            while let f = gone.next() { last = f }
            #expect(last == .gone, "\(system)")
        }
    }

    @Test(.enabled(if: folder != nil)) func transcriptReadsSwapImagesForStandIns() throws {
        for system in Self.linux {
            let recent = try text(system, "file-recent.out")
            let parts = recent.split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false)
            #expect(parts.count == 5 && UInt64(parts[1]) == 0, "\(system)")
            #expect(recent.contains(TranscriptImage.standInPrefix) && !recent.contains(String(repeating: "A", count: 2000)), "\(system)")
            for line in parts.last?.split(separator: "\n") ?? [] {
                #expect((try? JSONSerialization.jsonObject(with: Data(line.utf8))) != nil, "\(system): \(line.prefix(80))")
            }
            let whole = try text(system, "file-whole.out").split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
            #expect(whole.count == 3 && whole[0] == whole[1], "\(system): the whole file is whole lines")
            let history = try text(system, "file-history.out")
            #expect(history.hasPrefix("0\n") && history.contains(TranscriptImage.standInPrefix), "\(system)")
        }
    }

    /// The Mac's real tmux server, read with only BSD tools on PATH.
    @Test(.enabled(if: folder != nil)) func macScanParses() throws {
        guard let out = try? text("macos", "scan.out") else { return }
        #expect(!HostScan.parse(out, host: "mac").isEmpty)
        #expect(StateLog.parse(out, host: "mac").read != nil || !out.contains("@L"))
    }
}

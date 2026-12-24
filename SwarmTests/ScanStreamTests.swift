import Foundation
import Testing
@testable import Swarm

/// The scan stream: the host's loop and the parser that cuts its output back into scans.
struct ScanStreamTests {
    private static func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

    @Test func readsAWholeScan() {
        var frames = ScanFrames()
        let items = frames.feed(Self.bytes("@F~|~42\nline one\nline two\n@E~|~42\n"))
        #expect(items == [.scan("line one\nline two")])
    }

    @Test func readsHeartbeatsBetweenScans() {
        var frames = ScanFrames()
        #expect(frames.feed(Self.bytes("@H~|~42\n@F~|~42\nx\n@E~|~42\n@H~|~42\n")) == [.heartbeat, .scan("x"), .heartbeat])
    }

    /// A chunk can end anywhere, inside a line or inside a character.
    @Test func joinsScansSplitAcrossChunksAtAnyByte() {
        let text = "@H~|~7\n@F~|~7\nsession ~|~ café ☕️ ~|~ /Users/me\n@S~|~group~|~/web~|~Ünïcode~|~5\n@E~|~7\n"
        let all = Self.bytes(text)
        let expected: [ScanFrames.Item] = [.heartbeat, .scan("session ~|~ café ☕️ ~|~ /Users/me\n@S~|~group~|~/web~|~Ünïcode~|~5")]
        for size in [1, 2, 3, 5, 7, 13] {
            var frames = ScanFrames()
            var items: [ScanFrames.Item] = []
            var i = 0
            while i < all.count {
                items += frames.feed(all[i..<min(i + size, all.count)])
                i += size
            }
            #expect(items == expected, "chunks of \(size)")
        }
    }

    @Test func waitsForTheEnd() {
        var frames = ScanFrames()
        #expect(frames.feed(Self.bytes("@F~|~1\npartial\n")).isEmpty)
        #expect(frames.feed(Self.bytes("more\n@E~|~")).isEmpty)
        #expect(frames.feed(Self.bytes("1\n")) == [.scan("partial\nmore")])
    }

    /// Only the end with the scan's own token closes it.
    @Test func anotherTokensEndIsJustALine() {
        var frames = ScanFrames()
        #expect(frames.feed(Self.bytes("@F~|~1\na\n@E~|~2\nb\n@E~|~1\n")) == [.scan("a\n@E~|~2\nb")])
    }

    /// A start inside a scan means the loop restarted mid-scan: the cut-off scan is dropped.
    @Test func aNewStartDropsACutOffScan() {
        var frames = ScanFrames()
        #expect(frames.feed(Self.bytes("@F~|~1\nold\n@F~|~2\nnew\n@E~|~2\n@E~|~1\n")) == [.scan("new")])
    }

    /// An unchanged line comes as its number in the scan before, which may have come that way too.
    @Test func fillsInLinesTheLastScanHad() {
        var frames = ScanFrames()
        let sent = "@F~|~1\na\nb\nc\n@E~|~1\n@F~|~1\n@=~|~1\nB\n@=~|~3\n@E~|~1\n@F~|~1\n@=~|~3\n@=~|~2\n@E~|~1\n"
        #expect(frames.feed(Self.bytes(sent)) == [.scan("a\nb\nc"), .scan("a\nB\nc"), .scan("c\nB")])
    }

    @Test func looksLessOftenAtRest() {
        #expect(HostScan.streamScript(sockets: [], log: nil).contains("\nPACE=1.5\n"))
        #expect(HostScan.streamScript(sockets: [], log: nil, pace: .resting).contains("\nPACE=6\n"))
        // Even at rest it beats well before the app counts the stream dead.
        #expect(6 + Double(HostScan.Pace.heartbeat) < HostScan.silence)
    }

    @Test func ignoresStrayLinesAndKeepsEmptyScans() {
        var frames = ScanFrames()
        #expect(frames.feed(Self.bytes("noise\n\n@E~|~1\n@F~|~3\n@E~|~3\n")) == [.scan("")])
    }

    @Test func aScanParsesLikeAPoll() {
        let out = "~|~web~|~1~|~0~|~1700000100~|~1700000000~|~zsh~|~/tmp~|~0~|~JCA=~|~\n@L~|~9~|~10~|~0\n@S~|~seen~|~/web~|~5~|~h"
        var frames = ScanFrames()
        guard case .scan(let scan)? = frames.feed(Self.bytes("@F~|~1\n\(out)\n@E~|~1\n")).first else {
            Issue.record("no scan")
            return
        }
        let snapshot = HostScan.Snapshot(parsing: scan, host: "mini", readLog: true)
        #expect(snapshot.sessions.map(\.id) == ["mini//web"])
        #expect(snapshot.log?.read?.cursor == StateLog.Cursor(inode: "9", end: 10))
        #expect(snapshot.log?.sessions["mini//web"]?.seen == 5)
        #expect(HostScan.Snapshot(parsing: scan, host: "mini", readLog: false).log == nil)
    }

    // MARK: - The scripts

    @Test func streamScriptExitsWhenTheAppIsGone() {
        let script = HostScan.streamScript(sockets: ["work"], log: StateLog.Cursor(inode: "12", end: 345), cleanup: false)
        #expect(script.hasPrefix("exec 2>/dev/null"))
        #expect(script.contains("trap '' PIPE"))
        #expect(script.contains("|| exit 0"))
        #expect(script.contains("lino='12'; lfrom=345"))
        #expect(script.contains("'work'"))
        #expect(!script.contains("-delete"))
        #expect(HostScan.streamScript(sockets: [], log: nil).contains("-delete"))
        #expect(HostScan.stream(sockets: [], log: nil).silence == Double(HostScan.Pace.heartbeat * 3))
    }

    /// The scripts never change tmux: no hooks, options, keys or server commands.
    @Test func scriptsOnlyRead() {
        for script in [HostScan.script(sockets: ["a"]), HostScan.streamScript(sockets: ["a"], log: nil)] {
            for word in ["set-hook", "set-option", "set -g", "send-keys", "kill-server", "kill-session", "refresh-client"] {
                #expect(!script.contains(word), "\(word)")
            }
        }
    }

    @Test func aScanSkipsTheLogWhileTheStreamReadsIt() {
        #expect(!HostScan.script(sockets: [], log: .skip).contains("read_log\ntrue"))
        #expect(HostScan.script(sockets: [], log: .from(nil)).contains("lino=''; lfrom=0\nread_log"))
    }

    /// BSD grep refuses a repetition over 255, and stderr fails a scan: every `{n,m}` stays within it.
    @Test func repetitionsStayWithinBSDGrep() throws {
        let script = HostScan.streamScript(sockets: [], log: nil)
        let regex = try NSRegularExpression(pattern: #"\{(\d+)(,(\d+))?\}"#)
        for match in regex.matches(in: script, range: NSRange(script.startIndex..., in: script)) {
            for group in [1, 3] {
                guard let range = Range(match.range(at: group), in: script) else { continue }
                #expect((Int(script[range]) ?? 0) <= 255)
            }
        }
    }
}

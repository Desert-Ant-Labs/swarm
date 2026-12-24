import Foundation
import Testing
@testable import Swarm

/// The follow stream's output cut into frames, however its chunks fall.
struct TranscriptStreamTests {
    private func frames(_ output: String, chunk size: Int = .max) -> [TranscriptStream.Frame] {
        var frames = TranscriptStream.Frames()
        var found: [TranscriptStream.Frame] = []
        let bytes = Array(output.utf8)
        var start = 0
        while start < bytes.count {
            let end = min(start + size, bytes.count)
            frames.append(bytes[start..<end])
            while let frame = frames.next() { found.append(frame) }
            start = end
        }
        return found
    }

    private let output = "T 100 11 111\n{\"a\":1}\n{}\n" + "P 6\nline\n\n" + "H\n" + "S 50\n"

    @Test func everyKindOfFrame() {
        #expect(frames(output) == [
            .transcript(offset: 100, data: Data("{\"a\":1}\n{}\n".utf8)),
            .screen("line\n\n"),
            .heartbeat,
            .shrank,
        ])
        #expect(frames("G\n") == [.gone])
    }

    @Test func framesSplitAcrossChunks() {
        let whole = frames(output)
        for size in [1, 2, 3, 7, 13] {
            #expect(frames(output, chunk: size) == whole, "chunks of \(size)")
        }
    }

    @Test func waitsForTheWholeBody() {
        var frames = TranscriptStream.Frames()
        frames.append(Array("T 0 10 10\n12345".utf8))
        #expect(frames.next() == nil)
        frames.append(Array("6789\n".utf8))
        #expect(frames.next() == .transcript(offset: 0, data: Data("123456789\n".utf8)))
        #expect(frames.next() == nil)
    }

    @Test func unknownLinesAreSkipped() {
        #expect(frames("perl: warning\nP 1\nx") == [.heartbeat, .screen("x")])
    }

    @Test func screenFrameKeepsMultibyteText() {
        let screen = "❯ ✻ Working…"
        #expect(frames("P \(screen.utf8.count)\n\(screen)", chunk: 1) == [.screen(screen)])
    }

    /// Leaving a chat ends its stream, which runs in a task of its own.
    @Test func stoppingAFollowerStopsItsStream() async {
        let (ended, end) = AsyncStream<Bool>.makeStream()
        let (started, start) = AsyncStream<Void>.makeStream()
        let follower = Task {
            let stream = Task {
                start.finish()
                try? await Task.sleep(for: .seconds(30))
                end.yield(Task.isCancelled)
                end.finish()
            }
            await stream.joined()
        }
        for await _ in started {}
        follower.cancel()
        var stopped: Bool?
        for await value in ended { stopped = value }
        #expect(stopped == true)
    }
}

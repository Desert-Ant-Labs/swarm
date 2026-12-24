import Foundation
import Testing
@testable import SwarmHost

/// When a Desert Ant chat is worth a push, from the files it writes.
struct AntChatTests {
    private let working = AntStatus(state: "responding", working: true, transcript: "/a")
    private let idle = AntStatus(state: "idle", working: false, transcript: "/a")
    private func asking(_ id: String) -> AntStatus {
        AntStatus(state: "awaiting_approval", working: true, transcript: "/a", question: "Write to a.md", questionID: id)
    }
    private func turn(_ id: String, _ reason: String = "done") -> AntTurn { AntTurn(id: id, reason: reason, reply: "Done.", replyID: "r") }

    @Test func aReplyIsNewsOnce() {
        var watch = AntWatch()
        #expect(watch.look(idle) { turn("t1") } == nil)
        #expect(watch.look(working) { turn("t1") } == .moved)
        #expect(watch.look(working) { turn("t1") } == nil)
        #expect(watch.look(idle) { turn("t2") } == .finished(turn("t2")))
        #expect(watch.look(idle) { turn("t2") } == nil)
        // One that came and went between two looks.
        #expect(watch.look(idle) { turn("t3") } == .finished(turn("t3")))
    }

    @Test func eachQuestionIsNewsOnce() {
        var watch = AntWatch()
        #expect(watch.look(working) { nil } == nil)
        #expect(watch.look(asking("c1")) { nil } == .asks("Write to a.md"))
        #expect(watch.look(asking("c1")) { nil } == nil)
        #expect(watch.look(asking("c2")) { nil } == .asks("Write to a.md"))
        #expect(watch.look(working) { nil } == .moved)
        #expect(watch.look(idle) { turn("t1") } == .finished(turn("t1")))
    }

    @Test func whatIsThereAlreadyAndWhatYouStoppedAreNoNews() {
        var asked = AntWatch()
        #expect(asked.look(asking("c1")) { nil } == nil)
        var watch = AntWatch()
        // The model loading and being ready is no reply.
        #expect(watch.look(AntStatus(state: "loading_model", working: true)) { nil } == nil)
        #expect(watch.look(AntStatus(state: "idle", working: false)) { nil } == nil)
        #expect(watch.look(working) { nil } == .moved)
        #expect(watch.look(idle) { turn("t1", "stopped") } == .moved)
        // `/sessions` opens an older chat, whose last reply was long ago.
        #expect(watch.look(AntStatus(state: "idle", working: false, transcript: "/b")) { turn("old") } == nil)
        #expect(watch.look(AntStatus(state: "idle", working: false, transcript: "/b")) { turn("new") } == .finished(turn("new")))
    }

    @Test func theLastTurnComesFromTheFile() {
        let lines = [
            #"{"type":"user","id":"1","text":"Hi"}"#, #"{"type":"assistant","id":"2","text":"Old"}"#, #"{"type":"turn_end","id":"3","stopReason":"done"}"#,
            #"{"type":"user","id":"4","text":"Tighten it"}"#, #"{"type":"text_delta","id":"5","text":"I **tight"}"#,
            #"{"type":"assistant","id":"6","text":"I **tightened** `a.md`.\n\nDone."}"#, #"{"type":"turn_end","id":"7","stopReason":"done","error":null}"#,
        ]
        let last = AntTurn.last(transcriptTail: Data(lines.joined(separator: "\n").utf8))
        #expect(last?.id == "7" && last?.replyID == "6" && last?.body == "I tightened a.md. Done.")
        // No words of its own: not the reply before it.
        #expect(AntTurn.last(transcriptTail: Data((lines.prefix(4) + [lines[6]]).joined(separator: "\n").utf8))?.body == "Desert Ant replied.")
        #expect(AntTurn(id: "1", reason: "error", error: "Out of memory").body == "Stopped with an error: Out of memory")
        #expect(AntTurn(id: "1", reason: "repetition").body == "Stopped: the model kept repeating itself.")
    }

    @Test func theStatusFileIsRead() {
        let json = #"{"schema":1,"state":"awaiting_approval","working":true,"transcriptPath":"/x.jsonl","prompt":{"kind":"approval","callId":"c1","question":"? Write to a.md (+1 line)","options":[]}}"#
        let status = AntStatus.parse(Data(json.utf8))
        #expect(status == AntStatus(state: "awaiting_approval", working: true, transcript: "/x.jsonl", question: "Write to a.md (+1 line)", questionID: "c1"))
        #expect(AntStatus.parse(Data(#"{"schema":2,"state":"idle"}"#.utf8)) == nil)
    }

    @Test func aChatStartedFromAShellBelongsToItsPane() {
        let parents = "  1 0\n 10 1\n 20 10\n 30 20\n 99 1\n"
        #expect(PaneOwner.session(of: 30, parents: parents, panes: "10 my api\n11 web\n") == "my api")
        #expect(PaneOwner.session(of: 99, parents: parents, panes: "10 my api\n") == nil)
    }
}

import Foundation
import Testing
@testable import Swarm

/// Claude Code's JSONL lines, read into the conversation's events.
struct ClaudeTranscriptTests {
    private func events(_ lines: String...) -> [TranscriptEvent] {
        transcriptEvents(lines, parser: ClaudeTranscriptParser())
    }

    @Test func userMessageWithItsFolder() {
        let found = events(#"{"type":"user","uuid":"u1","timestamp":"2026-01-02T10:00:00.000Z","cwd":"/work/app","message":{"role":"user","content":"Fix the build"}}"#)
        #expect(found == [.workingDirectory("/work/app"), .user("Fix the build", images: [], id: "u1")])
    }

    @Test func assistantTextIsTrimmedAndIdentifiedByBlock() {
        let found = events(#"{"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"text","text":"  Done.\n"}]}}"#)
        #expect(found == [.assistant("Done.", id: "a1-0")])
    }

    @Test func toolCallAndItsResult() {
        let found = events(
            #"{"type":"assistant","uuid":"a2","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Bash","input":{"command":"ls -la","description":"List files"}}]}}"#,
            #"{"type":"user","uuid":"u2","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","content":"a\nb","is_error":false}]}}"#)
        let calls = toolCalls(in: found)
        #expect(calls.count == 1)
        #expect(calls.first?.id == "a2-0")
        #expect(calls.first?.call.id == "toolu_1")
        #expect(calls.first?.call.summary == "List files")
        #expect(calls.first?.call.detail == "ls -la")
        #expect(calls.first?.call.category == .command)
        #expect(found.last == .toolResult("toolu_1", text: "a\nb", isError: false))
    }

    @Test func pastedImageDropsItsMarker() {
        let found = events(#"{"type":"user","uuid":"u3","message":{"role":"user","content":[{"type":"text","text":"Look at this [Image #1]"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(pngBase64)"}}]}}"#)
        #expect(found == [.user("Look at this", images: [pngData], id: "u3")])
    }

    @Test func imageSourceNamesTheFile() {
        let found = events(#"{"type":"user","uuid":"u4","isMeta":true,"message":{"role":"user","content":"[Image: source: /tmp/shot.png]"}}"#)
        #expect(found == [.imageSource("/tmp/shot.png")])
    }

    @Test func queuedCommandReadsAsUserMessage() {
        let found = events(#"{"type":"attachment","uuid":"q1","attachment":{"type":"queued_command","prompt":"Also update the README"}}"#)
        #expect(found == [.user("Also update the README", images: [], id: "q1")])
    }

    @Test func sidechainLinesAreSkipped() {
        let found = events(#"{"type":"user","uuid":"s1","isSidechain":true,"message":{"role":"user","content":"subagent prompt"}}"#)
        #expect(found.isEmpty)
    }

    @Test func titleLine() {
        #expect(events(#"{"type":"ai-title","aiTitle":"Fix the login bug"}"#) == [.title("Fix the login bug")])
    }

    @Test func pastedContentTagsDontStopAMatch() {
        let source = ClaudeTranscripts()
        let pending = PendingMessages { source.textForMatching($0) }
        let sent = pending.normalized("A long message")
        let arrived = pending.normalized("<pasted_content source=\"x\">A long message</pasted_content>")
        #expect(PendingMessages.matches(sent: sent, arrived: arrived, images: 0))
    }

    @Test func questionResultCarriesTheMessage() {
        let source = ClaudeTranscripts()
        let question = toolCall("q", name: "AskUserQuestion", category: .question)
        #expect(source.message(inResult: "answered", of: question) == "answered")
        #expect(source.message(inResult: "output", of: toolCall("b")) == nil)
    }

    @Test func footerTakesSubagentLinesFromTheTranscript() {
        let start = Date(timeIntervalSince1970: 1000)
        let agent = BackgroundTask(id: "t", kind: .agent, title: "Review the parser changes", status: .running, startedAt: start)
        let lines = ["◯ general-purpose  Review…  39s", "2 background tasks"]
        let shown = ClaudePlugin().footer(lines, runningAgents: [agent], now: start.addingTimeInterval(65))
        #expect(shown.count == 2)
        #expect(shown[0].hasPrefix("◯ Review the parser changes  "))
        #expect(shown[1] == "2 background tasks")
        #expect(ClaudePlugin().footer(lines, runningAgents: [], now: start) == lines)
    }
}

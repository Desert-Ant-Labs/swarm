import Foundation
import Testing
@testable import Swarm

/// Pi session lines, read into the conversation's events.
struct PiTranscriptTests {
    private func events(_ lines: String...) -> [TranscriptEvent] {
        transcriptEvents(lines, parser: PiTranscriptParser())
    }

    @Test func userMessage() {
        let found = events(#"{"type":"message","id":"p1","timestamp":"2026-01-02T10:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Hi Pi"}]}}"#)
        #expect(found == [.user("Hi Pi", images: [], id: "p1")])
    }

    @Test func assistantTextAndToolCall() {
        let found = events(#"{"type":"message","id":"p2","message":{"role":"assistant","content":[{"type":"text","text":"Reading it"},{"type":"toolCall","id":"t1","name":"read","arguments":{"path":"/a/b.swift"}}]}}"#)
        #expect(found.first == .assistant("Reading it", id: "p2-0"))
        let calls = toolCalls(in: found)
        #expect(calls.first?.id == "p2-1")
        #expect(calls.first?.call.summary == "Read b.swift")
        #expect(calls.first?.call.category == .read)
    }

    @Test func toolResultWithImage() {
        let found = events(#"{"type":"message","id":"p3","message":{"role":"toolResult","toolCallId":"t1","isError":true,"content":[{"type":"text","text":"no such file"},{"type":"image","data":"\#(pngBase64)","mimeType":"image/png"}]}}"#)
        #expect(found == [.toolResult("t1", text: "no such file", isError: true), .toolImages("t1", [pngData])])
    }

    @Test func userImage() {
        let found = events(#"{"type":"message","id":"p4","message":{"role":"user","content":[{"type":"image","data":"\#(pngBase64)","mimeType":"image/png"}]}}"#)
        #expect(found == [.user("", images: [pngData], id: "p4")])
    }

    @Test func modelChange() {
        #expect(events(#"{"type":"model_change","modelId":"qwen3"}"#) == [.settings(model: "qwen3", effort: nil, permissions: nil)])
    }
}

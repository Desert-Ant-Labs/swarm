import Foundation
import Testing
@testable import Swarm

/// Codex rollout lines, read into the conversation's events.
struct CodexTranscriptTests {
    private func events(_ lines: String...) -> [TranscriptEvent] {
        transcriptEvents(lines, parser: CodexTranscriptParser())
    }

    @Test func userAndAssistantMessages() {
        let found = events(
            #"{"timestamp":"2026-01-02T10:00:00.000Z","type":"response_item","payload":{"type":"message","role":"user","id":"m1","content":[{"type":"input_text","text":"Run the tests"}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","id":"m2","content":[{"type":"output_text","text":"All pass."}]}}"#)
        #expect(found == [.user("Run the tests", images: [], id: "m1"), .assistant("All pass.", id: "m2")])
    }

    @Test func instructionsAreNotUserMessages() {
        let found = events(#"{"type":"response_item","payload":{"type":"message","role":"user","id":"m0","content":[{"type":"input_text","text":"<environment_context>cwd</environment_context>"}]}}"#)
        #expect(found.isEmpty)
    }

    @Test func shellCallAndItsOutput() {
        let found = events(
            #"{"type":"response_item","payload":{"type":"function_call","name":"shell","arguments":"{\"command\":[\"ls\",\"-la\"]}","call_id":"c1","id":"f1"}}"#,
            #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"c1","output":"total 0"}}"#)
        let calls = toolCalls(in: found)
        #expect(calls.count == 1)
        #expect(calls.first?.id == "f1")
        #expect(calls.first?.call.id == "c1")
        #expect(calls.first?.call.summary == "ls -la")
        #expect(calls.first?.call.category == .command)
        #expect(found.last == .toolResult("c1", text: "total 0", isError: false))
    }

    @Test func imageFromDataURL() {
        let found = events(#"{"type":"response_item","payload":{"type":"message","role":"user","id":"m3","content":[{"type":"input_text","text":"This one"},{"type":"input_image","image_url":"data:image/png;base64,\#(pngBase64)"}]}}"#)
        #expect(found == [.user("This one", images: [pngData], id: "m3")])
    }

    @Test func turnContextRecordsSettings() {
        let found = events(#"{"type":"turn_context","payload":{"cwd":"/w","model":"gpt-5","effort":"high","approval_policy":"never","sandbox_policy":{"type":"workspace-write"}}}"#)
        #expect(found == [.workingDirectory("/w"),
                          .settings(model: "gpt-5", effort: "High", permissions: "Approvals: never · Sandbox: workspace-write")])
    }
}

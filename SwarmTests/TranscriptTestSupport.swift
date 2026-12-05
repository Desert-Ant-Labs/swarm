import Foundation
@testable import Swarm

/// Events a parser makes of transcript lines, without the line dates every line starts with.
func transcriptEvents(_ lines: [String], parser: any TranscriptParser) -> [TranscriptEvent] {
    TranscriptRecorder.events(of: Data(lines.joined(separator: "\n").utf8), with: parser).filter {
        if case .lineDate = $0 { false } else { true }
    }
}

/// The tool calls among `events`.
func toolCalls(in events: [TranscriptEvent]) -> [(call: ToolCall, id: String)] {
    events.compactMap { if case .tool(let call, let id) = $0 { (call, id) } else { nil } }
}

/// A one-pixel PNG's header, enough to stand for image bytes.
let pngBase64 = "iVBORw0KGgo="
let pngData = Data(base64Encoded: pngBase64) ?? Data()

func toolCall(_ id: String, name: String = "Bash", category: ToolCall.Category = .command, questions: [ToolCall.Question] = []) -> ToolCall {
    var call = ToolCall(id: id, name: name, category: category, summary: name, detail: "")
    call.questions = questions
    return call
}

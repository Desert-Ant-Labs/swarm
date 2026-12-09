#if DEBUG
import Foundation
import SwiftUI

/// A made-up transcript read on the main actor, for demo mode, which has no host to follow.
struct DemoTranscript {
    private var thread: TranscriptThread
    private let parser: any TranscriptParser
    private var version = 0

    init(source: any TranscriptSource) {
        thread = TranscriptThread(source: source)
        parser = source.makeParser()
    }

    /// The thread with `data`'s lines read.
    mutating func read(_ data: Data, animated: Bool) -> TranscriptChange {
        let news = thread.append(TranscriptRecorder.events(of: data, with: parser), imagesIn: nil)
        version += 1
        return TranscriptChange(version: version, kind: animated ? .arrival : .reread, thread: thread, news: news, hasEarlier: false)
    }

    /// The lines a sent message brings in Claude Code's format, one by one as a live session
    /// writes them: the message, a reply, a tool and its result, and the last reply. `n` keeps
    /// ids apart between sends.
    static func lines(answering text: String, n: Int) -> [Data] {
        let records: [[String: Any]] = [
            ["type": "user", "uuid": "send-\(n)-u", "message": ["role": "user", "content": text]],
            ["type": "assistant", "uuid": "send-\(n)-a1", "message": ["role": "assistant", "id": "send-\(n)-m1",
             "content": [["type": "text", "text": "Checking the settings tests first."]]]],
            ["type": "assistant", "uuid": "send-\(n)-t", "message": ["role": "assistant", "id": "send-\(n)-m2",
             "content": [["type": "tool_use", "id": "toolu_send\(n)", "name": "Bash", "input": ["command": "npm test -- settings"]]]]],
            ["type": "user", "uuid": "send-\(n)-r", "message": ["role": "user",
             "content": [["type": "tool_result", "tool_use_id": "toolu_send\(n)", "content": "13 passed", "is_error": false]]]],
            ["type": "assistant", "uuid": "send-\(n)-a2", "message": ["role": "assistant", "id": "send-\(n)-m3",
             "content": [["type": "text", "text": "All 13 settings tests still pass after the change."]]]],
        ]
        return records.compactMap { try? JSONSerialization.data(withJSONObject: $0) }
    }
}

extension Conversation {
    /// Fills the conversation from a made-up transcript and screen, for demo mode: at once, on
    /// the main actor, so the demo opens with its conversation in place.
    func loadDemo(transcript: String, screen lines: [String]) {
        guard let source = agent.transcripts else { return }
        demo = DemoTranscript(source: source)
        demoRead(Data(transcript.utf8), animated: false)
        let read = agent.read(screen: lines)
        assume {
            $0 = ScreenState(working: read.working, status: read.status, prompt: read.prompt, suggestion: DebugFlag.demoSuggestion.value,
                             footer: read.footer, mode: read.mode, model: "Opus 5.5", effort: "Medium")
        }
        show(TranscriptStatus(loading: false))
    }

    private func demoRead(_ data: Data, animated: Bool) {
        guard let change = demo?.read(data, animated: animated) else { return }
        if animated { withAnimation(Motion.quick) { show(change) } } else { show(change) }
    }

    /// Plays out a send as a live session shows it, for checking how the thread moves: the
    /// message pending, then the transcript bringing it, a tool and its result, and the reply.
    /// With `sent` false, the messages arrive as from someone else, nothing pending.
    func demoSend(_ text: String, sent: Bool = true) async {
        let lines = DemoTranscript.lines(answering: text, n: items.count)
        if sent { showPending(text) }
        // The agent starts on it before the transcript has it, as Claude does.
        try? await Task.sleep(for: .seconds(0.5))
        assume { $0.working = true }
        try? await Task.sleep(for: .seconds(0.7))
        for (i, line) in lines.enumerated() {
            if i > 0 { try? await Task.sleep(for: .seconds(1.5)) }
            demoRead(line, animated: true)
        }
        assume { $0.working = false }
    }
}
#endif

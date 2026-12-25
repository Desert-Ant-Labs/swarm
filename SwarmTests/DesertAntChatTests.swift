import Foundation
import Testing
@testable import Swarm

/// `da chat` as Swarm follows it: its conversation file, its screen and its commands. The records
/// and screens are as the CLI wrote and drew them, a turn that read a file and appended a line.
struct DesertAntChatTests {
    private let turn = [
        #"{"cliVersion":"1.1.4","contextWindow":131072,"cwd":"/tmp/da-new","displayName":"Gemma 4 E4B","edition":"silver","id":"r_0001_9f6b00","model":"gemma-4-e4b","name":"da-new","pid":92976,"sessionId":"1b632f5f8f95","thinkingLevel":"on","thinkingVisible":false,"timestamp":"2026-12-21T18:39:36.613Z","toolsEnabled":true,"type":"session","version":1,"webEnabled":false,"workspace":"/tmp/da-new","workspaceMode":"rw"}"#,
        #"{"id":"r_0002_dcbe9b","text":"Read notes.md, then append a new last line: Second line.","timestamp":"2026-12-21T18:40:17.022Z","turnId":"t_0001_7bbab6","type":"user"}"#,
        #"{"arguments":{"path":"notes.md"},"callId":"call_B042066DB1AF_0","id":"r_0003_ff8fc1","timestamp":"2026-12-21T18:40:21.466Z","tool":"workspace_read_file","turnId":"t_0001_7bbab6","type":"tool_call"}"#,
        #"{"callId":"call_B042066DB1AF_0","declined":false,"elapsedMs":0.74,"id":"r_0004_355808","isError":false,"text":"notes.md (1 KB)","timestamp":"2026-12-21T18:40:21.468Z","tool":"workspace_read_file","turnId":"t_0001_7bbab6","type":"tool_result"}"#,
        #"{"arguments":{"append":true,"content":"Second line.","path":"notes.md"},"callId":"call_43D0DDBE522F_0","id":"r_0005_7f667a","timestamp":"2026-12-21T18:40:21.682Z","tool":"workspace_write_file","turnId":"t_0001_7bbab6","type":"tool_call"}"#,
        #"{"approvalId":"apr_7003046f","callId":"call_43D0DDBE522F_0","choices":[{"action":"once","key":"y","label":"yes"},{"action":"no","key":"n","label":"no"}],"diff":"...\n \n First line.\n+Second line.","forcePrompt":false,"id":"r_0006_27a11d","kind":"write","prompt":"? Append to notes.md (+1 line)","scope":"notes.md","timestamp":"2026-12-21T18:40:21.690Z","tool":"workspace_write_file","turnId":"t_0001_7bbab6","type":"approval_request"}"#,
        #"{"approvalId":"apr_7003046f","callId":"call_43D0DDBE522F_0","decision":"once","id":"r_0007_02fb30","key":"y","timestamp":"2026-12-21T18:40:27.731Z","tool":"workspace_write_file","turnId":"t_0001_7bbab6","type":"approval_response"}"#,
        #"{"callId":"call_43D0DDBE522F_0","declined":false,"edit":{"addedLines":1,"diff":"...\n \n First line.\n+Second line.","endLine":4,"path":"notes.md","removedLines":0,"snapshotId":"edit_7DC646E8","startLine":2},"elapsedMs":2.27,"id":"r_0008_ee0cc7","isError":false,"text":"appended notes.md (+1 line)","timestamp":"2026-12-21T18:40:27.734Z","tool":"workspace_write_file","turnId":"t_0001_7bbab6","type":"tool_result"}"#,
        #"{"id":"r_0009_aa","text":"Done: notes.md now ends with **Second line.**","timestamp":"2026-12-21T18:40:27.900Z","turnId":"t_0001_7bbab6","type":"assistant"}"#,
        #"{"id":"r_0010_992acb","stopReason":"done","timestamp":"2026-12-21T18:40:27.934Z","turnId":"t_0001_7bbab6","type":"turn_end","usage":{"completionTokens":0,"contextUsed":3890,"contextWindow":131072,"promptTokens":3890,"totalTokens":3890}}"#,
    ]

    @Test func readsATurnWithItsToolsAndTheEditsDiff() {
        let events = transcriptEvents(turn, parser: DesertAntTranscriptParser())
        #expect(events.contains(.workingDirectory("/tmp/da-new")))
        #expect(!events.contains { if case .title = $0 { true } else { false } })
        #expect(events.contains(.settings(model: "Gemma 4 E4B", effort: "Silver", permissions: nil)))
        #expect(events.contains(.user("Read notes.md, then append a new last line: Second line.", images: [], id: "r_0002_dcbe9b")))
        #expect(events.contains(.assistant("Done: notes.md now ends with **Second line.**", id: "r_0009_aa")))

        let calls = toolCalls(in: events)
        #expect(calls.map(\.call.summary) == ["Read notes.md", "Append to notes.md"])
        #expect(calls.map(\.call.category) == [.read, .edit])
        #expect(calls[1].call.edits == [.init(old: "\nFirst line.", new: "\nFirst line.\nSecond line.")])
        #expect(events.contains(.toolResult("call_43D0DDBE522F_0", text: "appended notes.md (+1 line)", isError: false)))
        // The edit shows once, with its diff, before its result.
        let order = events.compactMap { e -> String? in
            switch e {
            case .tool(let c, _): "call \(c.id)"
            case .toolResult(let id, _, _): "result \(id)"
            default: nil
            }
        }
        #expect(order == ["call call_B042066DB1AF_0", "result call_B042066DB1AF_0",
                          "call call_43D0DDBE522F_0", "result call_43D0DDBE522F_0"])
    }

    /// A declined edit is an error step; an edit never approved or answered still shows by the
    /// turn's end; a stopped turn says so.
    @Test func declinedAndStoppedTurns() {
        let lines = [
            #"{"arguments":{"path":"a.md","edits":[{"start_line":3,"end_line":3,"new_text":"Two."}]},"callId":"c1","id":"r1","timestamp":"2026-12-21T18:00:00.000Z","tool":"workspace_edit_file","type":"tool_call"}"#,
            #"{"callId":"c1","declined":true,"id":"r2","isError":false,"text":"","timestamp":"2026-12-21T18:00:05.000Z","tool":"workspace_edit_file","type":"tool_result"}"#,
            #"{"arguments":{"path":"b.md","content":"x"},"callId":"c2","id":"r3","timestamp":"2026-12-21T18:00:06.000Z","tool":"workspace_write_file","type":"tool_call"}"#,
            #"{"id":"r4","stopReason":"stopped","timestamp":"2026-12-21T18:00:07.000Z","type":"turn_end"}"#,
        ]
        let events = transcriptEvents(lines, parser: DesertAntTranscriptParser())
        let calls = toolCalls(in: events)
        #expect(calls.map(\.call.summary) == ["Edit a.md", "Write b.md"])
        #expect(calls[0].call.edits == [.init(old: "", new: "Two.")])
        #expect(events.contains(.toolResult("c1", text: "Declined", isError: true)))
        #expect(events.contains(.event("Interrupted", id: "r4")))
        #expect(events.last == .turnEnded(TurnEnd(stop: .interrupted)))
    }

    /// Some models write a tool's name as their reply before they call it.
    @Test func aToolsNameBeforeItsCallIsNotAReply() {
        let name = #"{"type":"assistant","id":"r1","itemId":"i1","text":"web_search"}"#
        let call = #"{"type":"tool_call","id":"r2","callId":"c1","tool":"web_search","arguments":{"query":"small models"}}"#
        let fetch = #"{"type":"tool_call","id":"r3","callId":"c2","tool":"web_fetch","arguments":{"url":"https://www.example.com/a"}}"#
        let end = #"{"type":"turn_end","id":"r4","stopReason":"stop"}"#
        let events = transcriptEvents([name, call, fetch, end], parser: DesertAntTranscriptParser())
        #expect(toolCalls(in: events).map(\.call.summary) == ["Search the web for small models", "Fetch example.com/a"])
        #expect(!events.contains(.assistant("web_search", id: "i1")))
        // With no call after it, it was the reply.
        #expect(transcriptEvents([name, end], parser: DesertAntTranscriptParser()).contains(.assistant("web_search", id: "i1")))
    }

    /// Thinking and a reply as they're written: each piece grows the item, and the whole text
    /// at the end settles it, under the same id.
    @Test func thinkingAndRepliesGrowAsTheyreWritten() {
        let lines = [
            #"{"type":"thinking_delta","id":"r1","itemId":"i1","timestamp":"2026-12-21T19:00:00.000Z","text":"The user wants "}"#,
            #"{"type":"thinking_delta","id":"r2","itemId":"i1","timestamp":"2026-12-21T19:00:00.200Z","text":"a line added."}"#,
            #"{"type":"assistant_delta","id":"r3","itemId":"i2","timestamp":"2026-12-21T19:00:00.400Z","text":"Adding "}"#,
            #"{"type":"thinking","id":"r4","itemId":"i1","timestamp":"2026-12-21T19:00:00.500Z","text":"The user wants a line added."}"#,
            #"{"type":"assistant_delta","id":"r5","itemId":"i2","timestamp":"2026-12-21T19:00:00.600Z","text":"it now."}"#,
            #"{"type":"assistant","id":"r6","itemId":"i2","timestamp":"2026-12-21T19:00:00.700Z","text":"Adding it now."}"#,
        ]
        #expect(transcriptEvents(lines, parser: DesertAntTranscriptParser()) == [
            .thinking("The user wants", id: "i1"),
            .thinking("The user wants a line added.", id: "i1"),
            .assistant("Adding", id: "i2"),
            .thinking("The user wants a line added.", id: "i1"),
            .assistant("Adding it now.", id: "i2"),
            .assistant("Adding it now.", id: "i2"),
        ])
        // In the thread, each is one item, whole.
        var thread = TranscriptThread(source: DesertAntTranscripts())
        _ = thread.append(TranscriptRecorder.events(of: Data(lines.joined(separator: "\n").utf8), with: DesertAntTranscriptParser()),
                          imagesIn: nil)
        #expect(thread.items.map(\.id) == ["i1", "i2"])
    }

    @Test func diffsBecomeReplacementsBetweenGaps() {
        let diff = " # Notes\n-Old line.\n+New line.\n...\n context\n+added"
        #expect(DesertAntTranscriptParser.changes(inDiff: diff) == [
            .init(old: "# Notes\nOld line.", new: "# Notes\nNew line."),
            .init(old: "context", new: "context\nadded"),
        ])
        #expect(DesertAntTranscriptParser.changes(inDiff: " only context").isEmpty)
    }

    @Test func specialistsAndWebReadByName() {
        let redact = DesertAntTranscriptParser.call(["tool": "desertant_redact", "callId": "c", "arguments": ["text": "Call Ann"]])
        #expect(redact.summary == "Redact")
        #expect(redact.detail == #"{"text":"Call Ann"}"#)
        let web = DesertAntTranscriptParser.call(["tool": "web_fetch", "callId": "w", "arguments": ["url": "https://desertant.com"]])
        #expect(web.category == .web)
        #expect(web.summary == "Fetch desertant.com")
    }

    @Test func usageIsTheContextAfterTheLastTurn() {
        let out = turn[0] + "\n@@\n" + turn[9] + "\n"
        let usage = DesertAntTranscripts.usage(fromChat: out)
        #expect(usage?.model == "Gemma 4 E4B")
        #expect(usage?.effort == "Silver")
        #expect(usage?.contextPercent == 3)
    }

    private let compaction = ###"{"contextWindow":32768,"droppedMessages":14,"id":"r_0042_c1","modifiedFiles":["post.md"],"readFiles":["bench.md","post.md"],"reason":"threshold","summary":"## Goal\nTighten the launch post.\n\n<read-files>\nbench.md\npost.md\n</read-files>\n<modified-files>\npost.md\n</modified-files>","timestamp":"2026-12-21T21:40:00.000Z","tokensAfter":3420,"tokensBefore":26840,"turnId":"t_0007_ab","type":"context_compaction"}"###

    /// A compaction is a divider with the summary under it, its files as plain lines.
    @Test func aCompactionIsATitledSummary() throws {
        let events = transcriptEvents([compaction], parser: DesertAntTranscriptParser())
        guard case .summary(let text, let id, let title)? = events.first else { Issue.record("no summary in \(events)"); return }
        #expect(id == "r_0042_c1")
        #expect(title == "Compacted from 27K to 3.4K tokens")
        #expect(text == "## Goal\nTighten the launch post.\n\n**Read:** `bench.md`, `post.md`  \n**Changed:** `post.md`\n\n_14 earlier messages folded into this summary._")
        // From a da that didn't count.
        #expect(DesertAntTranscripts.compactionTitle(["reason": "manual"]) == "Compacted the context")
        // The ring drops to what the compaction kept.
        #expect(DesertAntTranscripts.usage(fromChat: turn[0] + "\n@@\n" + compaction + "\n")?.contextPercent == 10)
    }

    @Test func theWorkingLineNamesItsPhase() {
        #expect(DesertAntPlugin.status(ofWorking: "── ⠋ Working · compacting context · 2s ──") == "Compacting context… 2s")
        #expect(TurnActivity.action(in: "Compacting context… 2s") == "Compacting context")
        #expect(DesertAntPlugin.status(ofWorking: "── ⠙ Working · reading · 1s ──") == "Reading prompt… 1s")
        #expect(DesertAntPlugin.status(ofWorking: "── ⠙ Working · Synthesizing · 22s ──") == "Reading results… 22s")
        // The server paging the weights in before the prompt reads.
        #expect(DesertAntPlugin.status(ofWorking: "── ⠋ Working · loading model · 34s ──") == "Loading model… 34s")
        #expect(TurnActivity.action(in: "Loading model… 34s") == "Loading model")
        // v1.1.6 said it with "the".
        #expect(DesertAntPlugin.status(ofWorking: "── ⠋ Working · loading the model · 3s ──") == "Loading model… 3s")
        #expect(DesertAntPlugin.status(ofWorking: "── ⠙ Working · Synthesizing · 1m 46s · 103 tokens ──") == "Synthesizing… 1m 46s 103 tokens")
        // A model reading a long prompt shows nothing for minutes: the row names it and waits.
        let reading = TurnActivity.make(blocks: [ChatBlock(id: "u", content: .user("Summarize our press release.", []))],
                                        status: "Reading prompt… 1m 3s")
        #expect(reading.title == "Reading prompt")
        #expect(reading.named)
        #expect(DesertAntPlugin.status(ofWorking: "── ⠸ Working · 1m 12s · 1.4k tokens ──") == "⠸ Working · 1m 12s · 1.4k tokens")
    }

    @Test func aMessageTheTranscriptLacksStartsAFreshTurn() {
        // The chat compacts before it records the new message: the row mustn't go on from the
        // turn before, with its steps, its thought and its start hours ago.
        let old = Date(timeIntervalSinceNow: -3 * 3600)
        var asked = ChatBlock(id: "u", content: .user("Summarize the press release.", []))
        asked.date = old
        let thought = ToolCall(id: "t", name: "thinking", category: .thinking, summary: "", detail: "Please summarize the press release.")
        let read = ToolCall(id: "r", name: "workspace_read_file", category: .read, summary: "Read press.md", detail: "press.md", result: "ok")
        let blocks = [asked, ChatBlock(id: "s", content: .tools([thought, read])), ChatBlock(id: "a", content: .assistant("Here's a summary."))]
        let sent = Date(timeIntervalSinceNow: -60)
        let fresh = TurnActivity.make(blocks: blocks, status: "Compacting context… 55s", sentAt: sent)
        #expect(fresh.title == "Compacting context")
        #expect(fresh.turnStart == sent)
        #expect(fresh.steps == 0)
        #expect(fresh.thought == nil)
        // Once the transcript has it, the turn reads from there as before.
        #expect(TurnActivity.make(blocks: blocks, status: nil, sentAt: old.addingTimeInterval(-60)).title == "Writing")
    }

    @Test func aReplyCutShortSaysWhetherTheContextFilled() {
        // As da-marketing's turn ended: a 424-line file read filled the 32K window.
        #expect(DesertAntTranscripts.lengthStop(["contextUsed": 32980, "contextWindow": 32768, "promptTokens": 32507])
                == "The reply stopped: the conversation filled the 32K context")
        #expect(DesertAntTranscripts.lengthStop(["contextUsed": 9000, "contextWindow": 32768]) == "The reply reached its token limit")
        #expect(DesertAntTranscripts.lengthStop(nil) == "The reply reached its token limit")
        #expect(DesertAntTranscripts.lengthStop(["contextUsed": 1_048_000, "contextWindow": 1_048_576])
                == "The reply stopped: the conversation filled the 1M context")
    }

    @Test func theUsagePopoverSaysWhyTheContextIsCapped() {
        let model = #"{"type":"session","model":"qwen4-35b-a3b","displayName":"Qwen4 35B-A3B","edition":"silver","contextWindow":32768}"#
        let end = #"{"type":"turn_end","usage":{"contextUsed":9000,"contextWindow":32768}}"#
        let state = #"{"schema":1,"pid":7,"state":"idle","working":false,"contextUsed":12000,"contextWindow":139264,"maxContextWindow":1048576,"contextNote":"At 1M tokens the model and its context cache need 36.8GB, more than the 26.8GB of available GPU memory."}"#
        let capped = DesertAntTranscripts.usage(fromChat: [model, end, state].joined(separator: "\n@@\n"))
        #expect(capped?.contextTokens == "12K of 136K")
        #expect(capped?.contextPercent == 9)
        #expect(capped?.contextNote == "Capped at 136K of the model's 1M. At 1M tokens the model and its context cache need 36.8GB, more than the 26.8GB of available GPU memory.")
        // An older chat writes no state file: the transcript's last turn counts.
        let old = DesertAntTranscripts.usage(fromChat: [model, end].joined(separator: "\n@@\n"))
        #expect(old?.contextTokens == "8.8K of 32K")
        #expect(old?.contextNote == nil)
        #expect(DesertAntTranscripts.contextNote(window: 32768, max: 32768, note: nil) == nil)
        #expect(DesertAntTranscripts.tokens(1_572_864) == "1.5M")
    }

    @Test func theStatusLineAndFileSayWhetherWebIsOn() {
        let on = "  Qwen4 35B-A3B (Silver) · swarm (rw) · web · 70K/1M ctx        /help · /model · /edition"
        let off = "  Qwen4 35B-A3B (Silver) · swarm (rw) · 70K/1M ctx        /help · /model · /edition"
        let narrow = "  Qwen4 35B-A3B (Silver) · 70K/1M ctx"
        #expect(DesertAntPlugin.web(inStatusLine: on) == true)
        #expect(DesertAntPlugin.web(inStatusLine: off) == false)
        // A narrow line drops "web" first, so it says nothing.
        #expect(DesertAntPlugin.web(inStatusLine: narrow) == nil)
        #expect(DesertAntPlugin().read(screen: ["  ❯ Message", on]).settings?.web == true)
        // The status file, read over the screen, has the last word.
        let file = #"{"schema":1,"pid":7,"state":"idle","working":false,"webEnabled":false,"updatedAt":1}"#
        var screen = AgentScreen()
        screen.settings = ChatSettings(web: true)
        #expect(DesertAntState.parse(file)?.applied(to: screen).settings?.web == false)
    }

    @Test func theTranscriptSaysWhetherWebIsOnAndTheFolderTakesEdits() {
        let lines = [#"{"type":"session","sessionId":"s","cwd":"/w","model":"qwen4-35b-a3b","webEnabled":true,"toolsEnabled":true,"workspaceMode":"rw"}"#,
                     #"{"type":"session_info","webEnabled":false,"workspaceMode":"ro"}"#]
        let events = TranscriptRecorder.events(of: Data(lines.joined(separator: "\n").utf8), with: DesertAntTranscriptParser())
        let reports = events.compactMap { if case .chatSettings(let s) = $0 { s } else { nil } }
        #expect(reports == [ChatSettings(web: true, tools: true, writable: true), ChatSettings(web: false, writable: false)])
    }

    @Test func v12StatusFileReportsEverySetting() throws {
        let file = #"{"schema":1,"pid":7,"state":"idle","working":false,"updatedAt":1,"webEnabled":true,"webAlwaysAllow":true,"autoEdit":true,"autoEditScope":"project","projectAllowCount":2,"projectAllowRules":["edit:docs/*.md","git:stage"],"contextMode":"128k","toolsEnabled":true,"temperature":0.7}"#
        let s = try #require(DesertAntState.parse(file)).settings
        #expect(s.webAccess == .always)
        #expect(s.autoEdit == .project)
        #expect(s.allowRules == ["edit:docs/*.md", "git:stage"])
        #expect(s.contextMode == "128k")
        #expect(s.tools == true)
        #expect(s.temperature == 0.7)
        // No maxTokens in a complete report is Auto, and takes the place of a limit set before.
        #expect(s.isComplete && s.replyLimit == nil)
        #expect(ChatSettings(replyLimit: 4096).updated(with: s).replyLimit == nil)
        // A chat with auto-edit's switch but not its scope has it on for the chat.
        let early = #"{"schema":1,"pid":7,"state":"idle","working":false,"updatedAt":1,"autoEdit":true}"#
        #expect(DesertAntState.parse(early)?.settings.autoEdit == .chat)
        // An older chat says nothing, so Chat Settings offers none of it.
        let old = #"{"schema":1,"pid":7,"state":"idle","working":false,"updatedAt":1}"#
        #expect(DesertAntState.parse(old)?.settings == ChatSettings())
        // A partial report keeps what's known.
        #expect(ChatSettings(replyLimit: 4096, writable: true).updated(with: ChatSettings(web: true)) == ChatSettings(web: true, replyLimit: 4096, writable: true))
    }

    @Test func eachSettingGoesToTheChatAsItsCommand() {
        let plugin = DesertAntPlugin()
        let off = ChatSettings(web: false, webAlways: false)
        let offButAllowed = ChatSettings(web: false, webAlways: true)
        let always = ChatSettings(web: true, webAlways: true)
        #expect(plugin.commands(for: .web(.off), from: always) == ["/web off"])
        #expect(plugin.commands(for: .web(.always), from: off) == ["/web always"])
        #expect(plugin.commands(for: .web(.ask), from: off) == ["/web on"])
        // /web on alone would go on without asking, as it was allowed for good.
        #expect(plugin.commands(for: .web(.ask), from: offButAllowed) == ["/web on", "/web ask"])
        #expect(plugin.commands(for: .web(.ask), from: always) == ["/web ask"])
        #expect(plugin.commands(for: .autoEdit(.off), from: off) == ["/auto-edit off"])
        #expect(plugin.commands(for: .autoEdit(.chat), from: off) == ["/auto-edit on"])
        #expect(plugin.commands(for: .autoEdit(.project), from: off) == ["/auto-edit save"])
        #expect(plugin.commands(for: .allow("docs/*.md"), from: off) == ["/allow docs/*.md"])
        #expect(plugin.commands(for: .disallow("edit:docs/*.md"), from: off) == ["/allow rm edit:docs/*.md"])
        #expect(plugin.commands(for: .clearAllowList, from: off) == ["/allow clear"])
        #expect(plugin.commands(for: .context("1m"), from: off) == ["/context 1m"])
        #expect(plugin.commands(for: .compact, from: off) == ["/compact"])
        #expect(plugin.commands(for: .tools(false), from: off) == ["/tools off"])
        #expect(plugin.commands(for: .replyLimit(nil), from: off) == ["/max-tokens auto"])
        #expect(plugin.commands(for: .replyLimit(8192), from: off) == ["/max-tokens 8192"])
        #expect(plugin.commands(for: .temperature(0.6), from: off) == ["/temp 0.6"])
        #expect(ClaudePlugin().commands(for: .web(.off), from: off).isEmpty)
    }

    /// As the v1.2 CLI writes its status file, read from a live chat.
    @Test func liveStatusFileNamesSizesInTokensAndTheFolderWhenThereIsOne() throws {
        let connected = #"{"schema":1,"pid":7,"state":"idle","working":false,"updatedAt":1,"contextMode":"65536","contextWindow":65536,"maxContextWindow":262144,"dir":"/Users/me/app","projectAllowRules":[],"webEnabled":true,"webAlwaysAllow":false}"#
        let s = try #require(DesertAntState.parse(connected)).settings
        #expect(s.contextMode == "64k")
        #expect(s.hasFolder == true)
        // Max already names the largest window, and 1M is past it.
        #expect(s.contextChoices.map(\.mode) == ["auto", "32k", "64k", "128k", "max"])
        let loose = #"{"schema":1,"pid":7,"state":"idle","working":false,"updatedAt":1,"contextMode":"auto","projectAllowRules":[]}"#
        #expect(DesertAntState.parse(loose)?.settings.hasFolder == false)
        #expect(ChatSettings.contextMode(reported: "max") == "max")
    }

    @Test func webOffKeepsAlwaysForWhenItsBackOn() {
        let always = ChatSettings(web: true, webAlways: true)
        // The chat keeps webAlwaysAllow on while web is off.
        #expect(ChatSettingChange.web(.off).isMade(in: ChatSettings(web: false, webAlways: true), before: always))
        #expect(PendingSetting.shown(always, with: [PendingSetting(change: .web(.off), before: always, at: .now)]).webAccess == .off)
    }

    @Test func aProtectedEditKeepsTheChatsWarningAndWords() throws {
        let screen = ["? Edit Package.swift (+1 line)",
                      "  ! Protected path (manifest): 'Package.swift' always asks for explicit confirmation.",
                      "  y edit once  ·  d full diff  ·  n no  ›"]
        let prompt = try #require(DesertAntPlugin.approval(in: screen))
        #expect(prompt.warnings == ["Protected path (manifest): 'Package.swift' always asks for explicit confirmation."])
        #expect(prompt.isScopedApproval)
        #expect(prompt.options.map(\.label) == ["Edit once", "Full diff", "No"])
        #expect(!prompt.context.contains { $0.hasPrefix("!") })
    }

    @Test func protectedPathsAndCommandRulesGoToTheChat() throws {
        let plugin = DesertAntPlugin()
        #expect(plugin.commands(for: .protect("pricing.md"), from: ChatSettings()) == ["/protect add pricing.md"])
        #expect(plugin.commands(for: .unprotect("pricing.md"), from: ChatSettings()) == ["/protect rm pricing.md"])
        #expect(plugin.commands(for: .clearProtected, from: ChatSettings()) == ["/protect clear"])
        let file = #"{"schema":1,"pid":7,"state":"idle","working":false,"updatedAt":1,"contextMode":"auto","dir":"/v","workspaceKind":"writing","protectedPaths":["pricing.md"]}"#
        let s = try #require(DesertAntState.parse(file)).settings
        #expect(s.isWriting && s.protectedPaths == ["pricing.md"])
        #expect(ChatSettings.ruleProblem("run:swift test") == nil)
        #expect(ChatSettings.ruleProblem("run:pytest") == nil)
        #expect(ChatSettings.ruleProblem("run:*") != nil)
        #expect(ChatSettings.ruleProblem("run:python3") != nil)
        #expect(ChatSettings.ruleProblem("run:make && rm x") != nil)
        #expect(ScopedApproval.alwaysAllow([.init(key: "a", label: "Yes to run:swift test for this session")]) == "Always allow \u{201C}swift test\u{201D}")
        #expect(ScopedApproval.alwaysAllow([.init(key: "a", label: "Yes to notes.md for this session")]) == "Always allow")
    }

    @Test func theModeComesFromTheFileAndGoesBackAsItsCommand() throws {
        let file = #"{"schema":1,"pid":7,"state":"idle","working":false,"updatedAt":1,"contextMode":"auto","mode":"plan","autoEdit":false,"autoEditScope":"off"}"#
        let s = try #require(DesertAntState.parse(file)).settings
        #expect(s.mode == .plan && s.shownMode == .plan)
        let plugin = DesertAntPlugin()
        #expect(plugin.commands(for: .mode(.plan), from: s) == ["/mode plan"])
        #expect(plugin.commands(for: .mode(.autoEdit), from: s) == ["/mode auto-edit"])
        #expect(plugin.commands(for: .mode(.ask), from: s) == ["/mode ask"])
        // From auto-edit, off clears what's saved for the project as well.
        let editing = ChatSettings(autoEdit: .project, mode: .autoEdit)
        #expect(plugin.commands(for: .mode(.ask), from: editing) == ["/auto-edit off"])
        #expect(ChatSettingChange.mode(.ask).isMade(in: ChatSettings(autoEdit: .project, mode: .ask), before: editing))
        // A chat without modes shows one from auto-edit.
        #expect(ChatSettings(autoEdit: .chat).shownMode == .autoEdit)
        #expect(ChatSettings(autoEdit: .off).shownMode == .ask)
    }

    @Test func anApprovalsHeadingSplitsOffItsSize() {
        #expect(ScopedApproval.heading("Edit notes.md (+1 line)") == ("Edit notes.md", "+1 line"))
        #expect(ScopedApproval.heading("Edit post.md (+3 -2 lines)") == ("Edit post.md", "+3 -2 lines"))
        #expect(ScopedApproval.heading("Fetch https://desertant.com/docs/") == ("Fetch https://desertant.com/docs/", nil))
        #expect(ScopedApproval.heading("Run git commit (staged files)") == ("Run git commit (staged files)", nil))
    }

    @Test func aSlidersTemperatureMatchesTheReportedTenth() {
        let before = ChatSettings(temperature: 0.6)
        let change = ChatSettingChange.temperature(0.1 * 3)
        #expect(change.isMade(in: ChatSettings(temperature: 0.3), before: before))
        #expect(!change.isMade(in: before, before: before))
    }

    @Test func aContextSizeWaitsUntilTheChatSetsIt() {
        var before = ChatSettings()
        before.contextMode = "auto"
        let picked = PendingSetting(change: .context("256k"), before: before, at: .now)
        #expect(PendingSetting.context(in: [picked], reported: before) == "256K")
        #expect(PendingSetting.context(in: [], reported: before) == nil)
        var set = before
        set.contextMode = "256k"
        #expect(PendingSetting.context(in: [picked], reported: set) == nil)
    }

    @Test func aChangeShowsUntilTheChatReportsIt() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let before = ChatSettings(web: true, webAlways: false, allowRules: [])
        let always = PendingSetting(change: .web(.always), before: before, at: t0)
        #expect(PendingSetting.shown(before, with: [always]).webAccess == .always)
        // A report from before the chat took the command doesn't undo it.
        #expect(PendingSetting.waiting([always], after: before, working: false, now: t0.addingTimeInterval(1)) == [always])
        #expect(PendingSetting.waiting([always], after: ChatSettings(web: true, webAlways: true, allowRules: []), working: false, now: t0.addingTimeInterval(1)).isEmpty)
        // One the chat never takes goes once it's idle a while, but waits out a reply.
        #expect(PendingSetting.waiting([always], after: before, working: false, now: t0.addingTimeInterval(7)).isEmpty)
        #expect(PendingSetting.waiting([always], after: before, working: true, now: t0.addingTimeInterval(30)) == [always])
        // A rule is written the chat's way, so any move in the rules settles it.
        let rule = PendingSetting(change: .allow("docs/*.md"), before: before, at: t0)
        #expect(PendingSetting.shown(before, with: [rule]).allowRules == ["docs/*.md"])
        #expect(PendingSetting.waiting([rule], after: ChatSettings(web: true, webAlways: false, allowRules: ["edit:docs/*.md"]), working: false, now: t0).isEmpty)
    }

    @Test func approvalsWithScopesAndLockedOnes() {
        let edit = ["? Edit notes.md (+1 line)", "y yes  ·  a yes to notes.md for this session  ·  p always allow in project  ·  d full diff  ·  n no  ›"]
        let card = DesertAntPlugin.approval(in: edit)
        #expect(card?.options.map(\.key) == ["y", "a", "p", "d", "n"])
        #expect(card?.isScopedApproval == true)
        let locked = ["? Edit notes.md (+1 line)", "y override lock once  ·  d full diff  ·  n no (keep locked)  ›"]
        #expect(DesertAntPlugin.approval(in: locked)?.isScopedApproval == true)
        #expect(AgentPrompt.isScoped(["y", "a", "p", "w", "n"]))
        #expect(!AgentPrompt.isScoped(["1", "2", "3"]))
        #expect(!AgentPrompt.isScoped(["y", "n", "e"]))
        #expect(ChatSettings.ruleProblem("git:commit") != nil)
        #expect(ChatSettings.ruleProblem("git:push") != nil)
        #expect(ChatSettings.ruleProblem("git:stage") == nil)
        #expect(ChatSettings.ruleProblem("src/**") == nil)
    }

    @Test func aDownloadShowsItsPercentageAndSize() {
        // As v1.1.8 writes it while `da chat` downloads the model it starts on.
        let file = #"{"detail":"8.3GB of 16.2GB","displayName":"Muse Glimmer 1.5","label":"Downloading Muse Glimmer 1.5","model":"muse-glimmer-1.5","pid":45636,"progress":0.5081373018116425,"queued":[],"schema":1,"server":"local","state":"downloading","tokens":0,"working":true}"#
        let status = DesertAntState.parse(file)?.status
        #expect(status == "Downloading Muse Glimmer 1.5… 50% · 8.3GB of 16.2GB")
        #expect(status.flatMap(TurnActivity.fraction) == 0.5)
        #expect(status.flatMap(TurnActivity.progressDetail) == "50% · 8.3GB of 16.2GB")
        let turn = [ChatBlock(id: "u", content: .user("Hi", []))]
        #expect(TurnActivity.make(blocks: turn, status: status, oneWord: true).title == "Downloading Muse Glimmer 1.5")
        // A progress left over from the download counts for nothing once it thinks.
        let thinking = #"{"schema":1,"pid":7,"state":"thinking","working":true,"label":"Foraging","progress":1,"updatedAt":1}"#
        #expect(DesertAntState.parse(thinking)?.status == "Foraging…")
        // Without a percentage after the words, there's no fraction.
        #expect(TurnActivity.fraction(in: "Thinking… 412 tokens") == nil)
        #expect(TurnActivity.fraction(in: "Raising 100% of the bar…") == nil)
    }

    @Test func antWordsAndAWaitForTheServerNameTheStep() {
        // v1.1.8's chat names its phases in ant words, some of them one word long.
        let scouting = #"{"schema":1,"pid":7,"state":"reading_prompt","working":true,"label":"Scouting","updatedAt":1}"#
        let status = DesertAntState.parse(scouting)?.status
        #expect(status == "Scouting…")
        let turn = [ChatBlock(id: "u", content: .user("Write 10 posts.", []))]
        #expect(TurnActivity.make(blocks: turn, status: status, oneWord: true).title == "Scouting")
        #expect(TurnActivity.make(blocks: turn, status: "Sifting sand…", oneWord: true).title == "Sifting sand")
        // Claude Code's one-word spinner still names nothing.
        #expect(TurnActivity.make(blocks: turn, status: "Flummoxing…").title == "Thinking")
        #expect(TurnActivity.make(blocks: turn, status: "Thinking…", oneWord: true).title == "Thinking")
        let waiting = #"{"schema":1,"pid":7,"state":"waiting_for_server","working":true,"label":"Waiting for server","detail":"14s","updatedAt":1}"#
        let state = DesertAntState.parse(waiting)
        #expect(state?.isWorking == true)
        #expect(TurnActivity.make(blocks: turn, status: state?.status, oneWord: true).title == "Waiting for server")
    }

    @Test func dirMovesTheWorkingFolder() {
        let lines = [
            #"{"type":"session","cwd":"/Users/me/marketing","model":"qwen4-35b-a3b","timestamp":"2026-12-22T13:00:00Z","id":"r1"}"#,
            #"{"type":"session_info","cwd":"/Users/me/launch-post","workspace":"/Users/me/launch-post","workspaceMode":"rw","timestamp":"2026-12-22T13:05:00Z","id":"r2"}"#,
        ]
        var thread = TranscriptThread(source: DesertAntTranscripts())
        _ = thread.append(TranscriptRecorder.events(of: Data(lines.joined(separator: "\n").utf8), with: DesertAntTranscriptParser()),
                          imagesIn: nil)
        #expect(thread.agentFolder == "/Users/me/launch-post")
        #expect(DesertAntPlugin().workingFolderCommand("/Users/me/My Notes") == "/dir /Users/me/My Notes")
        #expect(ClaudePlugin().workingFolderCommand("/tmp") == nil)
    }

    @Test func aStartingChatNamesTheModelItLoads() {
        let loading = DesertAntPlugin().read(screen: ["", "✱  Loading Qwen4 35B-A3B  45% "])
        #expect(loading.working)
        #expect(loading.status == "Loading Qwen4 35B-A3B… 45%")
        #expect(TurnActivity.action(in: loading.status ?? "") == "Loading Qwen4 35B-A3B")
        let download = DesertAntPlugin().read(screen: ["✲  Downloading Gemma 4 E4B  1.2 GB of 5.2 GB "])
        #expect(download.status == "Downloading Gemma 4 E4B… 1.2 GB of 5.2 GB")
        #expect(DesertAntPlugin.status(ofLoading: "Loading Gemma 4 E4B") == "Loading Gemma 4 E4B…")
        #expect(DesertAntPlugin().read(screen: ["  ❯ Message Gemma 4 E4B, or / for commands..."]).working == false)
    }

    /// A state file as v1.1.7's `da chat` writes it, waiting on an approval.
    static let approvalState = ###"{"schema":1,"pid":4242,"sessionId":"8f35afb356d8","transcript":"/tmp/t.jsonl","dir":"/tmp/notes","name":"notes","server":"local","state":"awaiting_approval","working":false,"label":"Append to notes.md (+1 line)","tokens":0,"updatedAt":1766400000000,"model":"gemma-4-e4b","displayName":"Gemma 4 E4B","edition":"Silver","contextUsed":3800,"contextWindow":131072,"queued":["and then run it"],"tool":{"callId":"c1","name":"workspace_write_file","summary":"Append to notes.md","startedAt":1766400000000},"prompt":{"kind":"approval","callId":"c1","question":"Append to notes.md (+1 line)","options":[{"key":"y","label":"Yes"},{"key":"a","label":"Yes to notes.md for this session"},{"key":"n","label":"No"}],"file":"notes.md","diff":[{"op":" ","line":1,"text":"First line."},{"op":"gap"},{"op":"+","line":4,"text":"A very long added line that the terminal would have wrapped onto two lines"}]},"notice":null}"###

    @Test func theStateFileTellsWhatTheChatDoes() throws {
        let state = try #require(DesertAntState.parse(Self.approvalState))
        let screen = DesertAntPlugin().read(screen: ["  ❯ Message Gemma 4 E4B, or / for commands..."], state: Self.approvalState)
        let prompt = try #require(screen.prompt)
        #expect(prompt.question == "Append to notes.md (+1 line)")
        #expect(prompt.options.map(\.key) == ["y", "a", "n"])
        #expect(prompt.edit?.file == "notes.md")
        #expect(prompt.edit?.changes.contains { $0.new.contains("wrapped onto two lines") } == true)
        #expect(screen.model == "Gemma 4 E4B" && screen.effort == "Silver")
        #expect(screen.queued == ["and then run it"])
        #expect(!screen.working)
        #expect(state.status == nil)
        #expect(DesertAntPlugin().state(status: "awaiting_approval", screen: AgentScreen()) == .needsYou)
        #expect(DesertAntPlugin().state(status: "reading_prompt", screen: AgentScreen()) == .working)
        #expect(DesertAntPlugin().state(status: "idle", screen: AgentScreen(working: true)) == .idle)
        // Without a file the screen decides, as for v1.1.6 and before.
        #expect(DesertAntPlugin().state(status: "", screen: AgentScreen(working: true)) == .working)

        let loading = ###"{"schema":1,"pid":1,"state":"loading_model","working":true,"label":"Loading model","detail":"45%","tokens":0,"updatedAt":1}"###
        let read = DesertAntPlugin().read(screen: ["✱  something else entirely"], state: loading)
        #expect(read.working)
        #expect(read.status == "Loading model… 45%")
        #expect(TurnActivity.action(in: read.status ?? "") == "Loading model")
        let thinking = ###"{"schema":1,"pid":1,"state":"thinking","working":true,"label":"Thinking","tokens":412,"updatedAt":1}"###
        #expect(DesertAntState.parse(thinking)?.status == "Thinking… 412 tokens")
        #expect(DesertAntState.parse(###"{"schema":2,"pid":1,"state":"idle","working":false,"updatedAt":1}"###) == nil)
    }

    /// The file the chat wrote at an approval on a real run, its server's name made neutral.
    static let liveApproval = ###"{"contextUsed":0,"contextWindow":32768,"dir":"/tmp/ant-status","displayName":"Qwen4 35B-A3B","edition":"Silver","label":"? Append to notes.md (+1 line)","lastProgressAt":1797921887691,"model":"qwen4-35b-a3b","name":"ant-status","phaseStartedAt":1797921887691,"pid":44614,"prompt":{"callId":"call_88A085A1228D_0","diff":[{"line":1,"op":" ","text":"First line."},{"line":2,"op":"+","text":"Second line."}],"file":"notes.md","kind":"approval","options":[{"key":"y","label":"yes"},{"key":"a","label":"yes to notes.md for this session"},{"key":"n","label":"no"}],"question":"? Append to notes.md (+1 line)"},"queued":[],"schema":1,"server":"https://build-box.example.com:8080","sessionId":"66471e323225","state":"awaiting_approval","tokens":39,"tool":{"callId":"call_88A085A1228D_0","name":"workspace_write_file","startedAt":1797921887672,"summary":"workspace_write_file(append=true, content=\"Second line.\")"},"transcript":"/tmp/t.jsonl","turnStartedAt":1797921849356,"updatedAt":1797921891249,"working":true}"###

    @Test func aLiveApprovalReadsAsTheCard() throws {
        let screen = DesertAntPlugin().read(screen: [], state: Self.liveApproval)
        let prompt = try #require(screen.prompt)
        #expect(prompt.question == "Append to notes.md (+1 line)")
        #expect(prompt.options.map(\.label) == ["Yes", "Yes to notes.md for this session", "No"])
        #expect(prompt.edit?.file == "notes.md")
        #expect(prompt.edit?.changes.map(\.new).joined().contains("Second line.") == true)
        #expect(!screen.working)
        #expect(screen.status == nil)
        #expect(DesertAntPlugin().state(status: "awaiting_approval", screen: screen) == .needsYou)
    }

    @Test func theCaptureCarriesTheStateFileOnItsLastLine() {
        let (lines, state) = ScreenReader.split("one\ntwo\n\u{1E}S {\"schema\":1}\n")
        #expect(lines == ["one", "two"])
        #expect(state == "{\"schema\":1}")
        #expect(ScreenReader.split("one\ntwo").state == nil)
    }

    @Test func gitAndSymbolStepsReadAsWords() {
        func step(_ tool: String, _ args: [String: Any]) -> ToolCall {
            DesertAntTranscriptParser.call(["tool": tool, "callId": "c", "arguments": args])
        }
        #expect(step("workspace_git", ["action": "status"]).summary == "Git status")
        let diff = step("workspace_git", ["action": "diff", "path": "docs/README.md", "staged": true])
        #expect(diff.summary == "Git diff README.md (staged)")
        #expect(diff.detail == "git diff --cached 'docs/README.md'")
        #expect(diff.category == .command)
        #expect(step("workspace_git", ["action": "commit", "message": "Tighten the intro\n\nMore."]).summary == "Git commit: Tighten the intro")
        #expect(step("workspace_git", ["action": "log", "search": "parseDiff"]).summary == "Git log for \"parseDiff\"")
        #expect(step("workspace_git", ["action": "stage", "all": true]).summary == "Git stage all changes")
        #expect(step("workspace_git", ["action": "checkout", "branch": "fix/intro", "create": true]).summary == "Git new branch fix/intro")
        #expect(step("workspace_git", ["action": "stash", "stash_action": "pop"]).summary == "Git stash pop")
        var status = step("workspace_git", ["action": "status"])
        status.result = "On branch main"
        #expect(StepsRow.done(status) == "Git status")
        let symbols = step("workspace_search_files", ["query": "TurnActivity", "symbols": true])
        #expect(symbols.summary == "Find symbols for TurnActivity")
        #expect(StepWords.done(symbols.summary) == "Found symbols for TurnActivity")
    }

    @Test func skillsJoinTheSlashCommandsWithATag() {
        let json = #"{"commands":[{"name":"/model","description":"Switch language model"},{"name":"/proofread","description":"Old entry"}],"skills":[{"name":"proofread","description":"Fix typos and grammar","category":"writing","source":"builtin"},{"name":"release-notes","description":"Draft release notes","category":"custom","source":"project","requiresArg":true},{"name":"bad name","description":"x"}]}"#
        #expect(DesertAntTranscripts.commands(in: json) == [
            SlashCommand(name: "proofread", detail: "Fix typos and grammar", tag: "Writing"),
            SlashCommand(name: "release-notes", detail: "Draft release notes …", tag: "Project"),
            SlashCommand(name: "model", detail: "Switch language model"),
        ])
    }

    @Test func slashCommandsFromTheCLI() {
        let json = #"{"commands":[{"name":"/model","arguments":"[model]","description":"Switch language model"},{"name":"/new","description":"Start a fresh chat"}]}"#
        #expect(DesertAntTranscripts.commands(in: json) == [SlashCommand(name: "model", detail: "Switch language model"),
                                                            SlashCommand(name: "new", detail: "Start a fresh chat")])
        #expect(DesertAntTranscripts.commands(in: "error: unknown option").isEmpty)
        #expect(DesertAntTranscripts().modelCommand("qwen4-35b-a3b") == "/model qwen4-35b-a3b")
        #expect(DesertAntTranscripts().effortCommand("standard") == "/edition standard")
    }

    // MARK: - Screen

    private let card = [
        "  ╭──────────────────────────────────────────────────────────────────────────╮",
        "  │  ✱ Desert Ant Labs                                Gemma 4 E4B   Silver   │",
        "  │    Apple M4 Max · 36GB · 128K ctx · da-new (rw) · 21 tools               │",
        "  ╰──────────────────────────────────────────────────────────────────────────╯",
        "  Session: da-new",
        "",
        "  ❯ Read notes.md, then append a new last line: Second line.",
        "",
        "  ● workspace_read_file(path=\"notes.md\")  1ms",
        "    └ notes.md (1 KB)",
    ]

    @Test func anApprovalIsAPromptAnsweredByOneKey() throws {
        let screen = DesertAntPlugin().read(screen: card + [
            "? Append to notes.md (+1 line)",
            "     ...",
            "   3   First line.",
            "   4 + Second line.",
            "  y yes  ·  a yes to notes.md for this session  ·  n no  ›",
        ])
        let prompt = try #require(screen.prompt)
        #expect(prompt.question == "Append to notes.md (+1 line)")
        #expect(prompt.options.map(\.key) == ["y", "a", "n"])
        #expect(prompt.options.map(\.label) == ["Yes", "Yes to notes.md for this session", "No"])
        #expect(prompt.edit == .init(file: "notes.md", changes: [.init(old: "First line.", new: "First line.\nSecond line.")]))
        #expect(prompt.context.isEmpty)
        #expect(DesertAntPlugin.diff(in: ["   3 - Old.", "   3 + New.", "   4 +", "   5", "   6   Same."])
                == [.init(old: "Old.\n\nSame.", new: "New.\n\n\nSame.")])
        #expect(DesertAntPlugin().keys(choosing: prompt.options[0], in: prompt) == ["y"])
        #expect(DesertAntPlugin().state(status: nil, screen: screen) == .needsYou)
    }

    /// As a 300-word overwrite showed: the question scrolled away, lines wrapped.
    @Test func anApprovalWhoseQuestionScrolledAwayStillAsks() throws {
        let screen = DesertAntPlugin().read(screen: [
            "       hardware efficiency and the maturity of model quantization.",
            "   2",
            "   3 - First line.",
            "   4 - Done.",
            "   3 + Furthermore, on-device models offer superior speed. Tasks that might require network",
            "       latency, such as real-time speech transcription, run at once.",
            "  y yes  ·  a yes to notes.md for this session  ·  n no  ›",
        ])
        let prompt = try #require(screen.prompt)
        #expect(prompt.question == "Change notes.md")
        #expect(prompt.options.map(\.key) == ["y", "a", "n"])
        #expect(prompt.edit == .init(file: "notes.md", changes: [.init(
            old: "\nFirst line.\nDone.",
            new: "\nFurthermore, on-device models offer superior speed. Tasks that might require network latency, such as real-time speech transcription, run at once.")]))
        // Answered, the key follows the arrow and nothing waits.
        #expect(DesertAntPlugin().read(screen: ["   3 + Done.", "  y yes  ·  n no  › y"]).prompt == nil)
    }

    @Test func aReadOrAnEditOpensItsFile() {
        #expect(ToolCall(id: "1", name: "workspace_edit_file", category: .edit, summary: "Edit notes.md", detail: "notes.md").file == "notes.md")
        #expect(ToolCall(id: "2", name: "Bash", category: .command, summary: "Run", detail: "ls").file == nil)
        #expect(ToolCall(id: "3", name: "workspace_list_files", category: .read, summary: "List docs", detail: "docs/").file == nil)
        #expect(FileLinks.path(of: FileLinks.url("docs/a b.md")!) == "docs/a b.md")
    }

    @Test func workingThenDoneWithTheModelInTheStatusLine() {
        let working = DesertAntPlugin().read(screen: card + ["", "── ⠸ Working · 3s ──"])
        #expect(working.working)
        #expect(working.prompt == nil)
        #expect(working.status == "⠸ Working · 3s")
        #expect(TurnActivity.tokens(in: "⠸ Working · 12s · 412 tokens") == "412 tokens")

        let done = DesertAntPlugin().read(screen: card + [
            "? Append to notes.md (+1 line)",
            "  y yes  ·  a yes to notes.md for this session  ·  n no  › y",
            "  ● workspace_write_file(append=true, content=\"Second line.\")  2ms",
            "    └ appended notes.md (+1 line)",
            "  The line is added at the end of notes.md as you asked.",
            "",
            "  0.0 tok/s · 0 tok · 181ms ttft · 475MB",
            "",
            "  ────────────────────────────────────────────────────────────────────────────",
            "  ❯ Message Gemma 4 E4B, or / for commands...",
            "  ────────────────────────────────────────────────────────────────────────────",
            "  Gemma 4 E4B (Silver) · da-new (rw) · 3.8K/128K ctx    /help · /model · /edition",
        ])
        #expect(!done.working)
        #expect(done.prompt == nil)
        #expect(done.headline == "The line is added at the end of notes.md as you asked.")
        #expect(done.model == "Gemma 4 E4B")
        #expect(done.effort == "Silver")
    }

    @Test func downloadingAndLoadingCountAsWorking() {
        #expect(DesertAntPlugin().read(screen: ["Downloading Qwen4 35B-A3B  1.2 GB of 19.0 GB"]).working)
        #expect(DesertAntPlugin().read(screen: ["Loading Qwen4 35B-A3B"]).working)
    }

    // MARK: - Sessions

    /// A `da chat` the scan found is a conversation; the CLI's other commands, such as `da serve`
    /// typed in a shell, are terminals; Pi is Pi on any model.
    @Test func onlyTheChatIsAConversation() {
        let chat = HostScan.parse([HostScanTests.sessionLine(name: "notes", command: "desertant"),
                                   HostScanTests.paneLine(pane: "%7", session: "notes", pid: 700),
                                   "@A~|~desert-ant~|~701~|~700~|~~|~1b632f5f8f95~|~notes:@7.%7~|~~|~~|~2026-12-21T18:40:27.934Z"]
            .joined(separator: "\n"), host: "mb").first
        #expect(chat?.agent?.name == "Desert Ant")
        #expect(chat?.run?.conversation == "1b632f5f8f95")
        #expect(chat?.hasConversation == true)
        #expect(chat.map(SessionStore.Identity.init)?.hasConversation == true)

        let serve = HostScan.parse(HostScanTests.sessionLine(name: "models", command: "desertant"), host: "mb").first
        #expect(serve?.agent?.name == "Desert Ant")
        #expect(serve?.hasConversation == false)

        let pi = HostScan.parse([HostScanTests.sessionLine(name: "notes", command: "pi"),
                                 HostScanTests.paneLine(pane: "%7", session: "notes", pid: 700),
                                 "@A~|~pi~|~701~|~700~|~~|~01a2~|~notes:@7.%7~|~~|~~|~2026-12-16T21:30:00.000Z"]
            .joined(separator: "\n"), host: "mb").first
        #expect(pi?.agent?.name == "Pi")
        #expect(pi?.hasConversation == true)
    }

    /// The scan and the locate script find the chat by its process and its file by the pid.
    @Test func findsTheChatByItsProcessAndItsFileByPid() throws {
        let scan = try #require(DesertAntPlugin().scanScript)
        #expect(scan.contains(#"(n == "da" || n == "desertant") && $4 == "chat""#))
        #expect(scan.contains(#"grep -q "\"pid\":$pid[,}]" "$f""#))
        #expect(scan.contains("@A~|~desert-ant~|~"))
        let session = HostScan.parse(HostScanTests.sessionLine(name: "notes", command: "desertant"), host: "mb")[0]
        let locate = DesertAntTranscripts().locateScript(session: session)
        #expect(locate.contains("list-panes -s -t '=notes'"))
        #expect(locate.contains(DesertAntTranscripts.fileOfPid))
    }
}

struct DesertAntDownloadsTests {
    @Test func daStateCarriesBytesAndADeadProcessFailed() {
        let found = DesertAntDownloads.parse("""
            @D 1 {"model":"qwen3.5-4b","edition":"silver","state":"downloading","completedBytes":1150000000,"totalBytes":2300000000,"pid":42}
            @D 0 {"model":"gemma-4-e2b","edition":"silver","state":"downloading","completedBytes":10,"totalBytes":100,"pid":43}
            @D 0 {"model":"ministral-3-3b","edition":"silver","state":"done","completedBytes":100,"totalBytes":100,"pid":44}
            @P qwen3.5-4b downloading
            @P inkling-2-mini failed Not enough disk space
            @P qwen3.5-9b done
            """)
        #expect(found["qwen3.5-4b"]?.fraction == 0.5)
        #expect(found["qwen3.5-4b"]?.isRunning == true)
        #expect(found["gemma-4-e2b"]?.state == .failed)
        #expect(found["ministral-3-3b"]?.state == .done)
        #expect(found["inkling-2-mini"] == ModelDownload(model: "inkling-2-mini", state: .failed, error: "Not enough disk space"))
        #expect(found["qwen3.5-9b"]?.state == .done)
        #expect(found["qwen3.5-9b"]?.fraction == nil)
    }

    @Test func deletingSaysWhyAModelStays() {
        #expect(DesertAntDownloads.deleteProblem(#"{ "model" : "qwen3.5-4b", "removed" : true, "freed" : "2.3GB" }"#) == nil)
        // Its files were gone already, such as deleted in a terminal.
        #expect(DesertAntDownloads.deleteProblem(#"{ "model" : "qwen3.5-4b", "removed" : false }"#) == nil)
        #expect(DesertAntDownloads.deleteProblem("@used\n") == "A chat or server is using it.")
        #expect(DesertAntDownloads.deleteProblem("Error: Couldn't delete it.\n") == "Couldn't delete it.")
        #expect(DesertAntDownloads.deleteProblem("") == "The Desert Ant CLI didn't answer.")
    }

    @Test func onlyPlainModelIdsGoIntoScripts() {
        #expect(DesertAntDownloads.isPlain("qwen3.5-4b"))
        #expect(!DesertAntDownloads.isPlain("a'; rm -rf ~"))
        #expect(!DesertAntDownloads.isPlain("--standard"))
        #expect(!DesertAntDownloads.isPlain(""))
    }
}

struct ShiftTabModeTests {
    @Test func shiftTabStepsThroughTheChatsModes() {
        #expect(ComposerModel.mode(after: .plan, autoEditAllowed: true) == .ask)
        #expect(ComposerModel.mode(after: .ask, autoEditAllowed: true) == .autoEdit)
        #expect(ComposerModel.mode(after: .autoEdit, autoEditAllowed: true) == .plan)
        #expect(ComposerModel.mode(after: .ask, autoEditAllowed: false) == .plan)
    }
}

/// How turns end, and what the thread keeps when the chat takes one back or drops it.
struct DesertAntTurnTests {
    private func thread(_ lines: [String]) -> TranscriptThread {
        var thread = TranscriptThread(source: DesertAntTranscripts())
        _ = thread.append(transcriptEvents(lines, parser: DesertAntTranscriptParser()), imagesIn: nil)
        return thread
    }

    private func user(_ id: String, _ text: String) -> String { #"{"type":"user","id":"\#(id)","text":"\#(text)"}"# }
    private func reply(_ id: String, _ text: String) -> String { #"{"type":"assistant","id":"\#(id)","text":"\#(text)"}"# }
    private func end(_ id: String, _ reason: String, _ more: String = "") -> String {
        #"{"type":"turn_end","id":"\#(id)","stopReason":"\#(reason)"\#(more)}"#
    }
    private func rewind(_ reason: String) -> String { #"{"type":"history_rewind","id":"w","reason":"\#(reason)","removedTurns":1,"remainingTurns":1}"# }

    @Test func aLoopSaysSoAndWhereItWas() {
        let thinking = thread([user("u", "Hi"), end("e", "stopped", #","error":"Generation stopped: repetition loop detected while thinking.""#)])
        #expect(thinking.lastTurn == TurnEnd(stop: .repeating(thinking: true), kept: false))
        #expect(thinking.items.last?.kind == .event("Stopped: the model kept repeating itself while thinking"))
        let output = thread([user("u", "Hi"), reply("a", "la la la"), end("e", "stopped", #","error":"Generation stopped: repetition loop detected in output.""#)])
        #expect(output.lastTurn == TurnEnd(stop: .repeating(thinking: false), kept: false))
    }

    @Test func whyAReplyStopped() {
        #expect(thread([user("u", "Hi"), reply("a", "Hello"), end("e", "done")]).lastTurn == TurnEnd())
        #expect(thread([user("u", "Hi"), reply("a", "Hel"), end("e", "stopped")]).lastTurn == TurnEnd(stop: .interrupted))
        #expect(thread([user("u", "Hi"), end("e", "stopped")]).lastTurn == TurnEnd(stop: .interrupted, kept: false))
        #expect(thread([user("u", "Hi"), reply("a", "Hel"), end("e", "length")]).lastTurn == TurnEnd(stop: .replyLimit))
        let full = end("e", "length", #","usage":{"contextUsed":65000,"contextWindow":65536}"#)
        #expect(thread([user("u", "Hi"), reply("a", "Hel"), full]).lastTurn == TurnEnd(stop: .contextFull))
        #expect(thread([user("u", "Hi"), end("e", "stopped"), user("u2", "Other")]).lastTurn == nil)
    }

    /// Undo and retry take the last turn out, as the chat did, and fold what it said into a row.
    @Test func aTurnTakenBackLeavesTheThread() {
        let two = [user("u1", "One"), reply("a1", "First"), end("e1", "done"), user("u2", "Two"), reply("a2", "Second"), end("e2", "done")]
        #expect(thread(two + [rewind("undo")]).items.map(\.id) == ["u1", "a1", "u2-earlier"])
        let retried = thread(two + [rewind("retry"), user("u3", "Two"), reply("a3", "Better")])
        #expect(retried.items.map(\.id) == ["u1", "a1", "u2-earlier", "u3", "a3"])
        #expect(retried.items[2].kind == .summary("> Two\n\nSecond", title: "Earlier version"))
        #expect(retried.blocks.all.count == 5)
        // The turn was read before this window: a line says what happened.
        #expect(thread([rewind("undo")]).items.map(\.kind) == [.event("Undid the last turn")])
    }

    /// The chat drops a turn stopped before its answer: undoing takes the one before, and trying
    /// again sends the message again, which the thread shows once.
    @Test func aDroppedTurnIsPassedOver() {
        let lines = [user("u1", "One"), reply("a1", "First"), end("e1", "done"), user("u2", "Two"), end("e2", "stopped")]
        #expect(thread(lines + [user("u3", "Two")]).items.map(\.id) == ["u1", "a1", "u3"])
        #expect(thread(lines + [user("u3", "Three")]).items.map(\.id) == ["u1", "a1", "u2", "e2", "u3"])
        #expect(thread(lines + [rewind("undo")]).items.map(\.id) == ["u1-earlier"])
    }

    /// A summary made in a turn that then stopped isn't in use, and its line says so.
    @Test func aCompactionUndoneSaysSo() {
        let compaction = #"{"type":"context_compaction","id":"c","turnId":"t","reason":"threshold","tokensBefore":27000,"tokensAfter":3000,"summary":"So far"}"#
        let stopped = thread([user("u", "Hi"), compaction, reply("a", "Hel"), end("e", "stopped")])
        #expect(stopped.lastTurn?.kept == false)
        #expect(stopped.items.map(\.id) == ["u", "c", "a", "e"])
        #expect(stopped.items[1].kind == .summary("So far", title: "Compacted, then undone when the reply stopped"))
    }

    /// A turn's work folds into one row, with the short lines a model writes between its steps;
    /// a longer message, and the answer, stay messages.
    @Test func workFoldsIntoOneRow() {
        func call(_ id: String) -> String {
            #"{"type":"tool_call","id":"r\#(id)","callId":"\#(id)","tool":"workspace_read_file","arguments":{"path":"\#(id).md"}}"#
        }
        func thought(_ id: String) -> String { #"{"type":"thinking","id":"\#(id)","text":"Reading on."}"# }
        let turn = thread([user("u", "Hi"), thought("t1"), reply("m1", "Let me look at the draft."), call("c1"),
                           thought("t2"), reply("m2", "Now the notes:"), call("c2"), thought("t3"), reply("a", "Done."), end("e", "done")])
        #expect(turn.blocks.all.count == 3)
        guard case .tools(let calls) = turn.blocks.all[1].content else { Issue.record("not a run"); return }
        #expect(calls.map(\.id) == ["t1", "m1", "c1", "t2", "m2", "c2", "t3"])
        #expect(calls.filter(\.isRemark).map(\.id) == ["m1", "m2"])
        #expect(turn.blocks.all[2].content == .assistant("Done."))
        let long = thread([user("u", "Hi"), reply("m", String(repeating: "Mostly yes. ", count: 30)), call("c")])
        #expect(long.blocks.all.count == 3)
    }

    @Test func thinkingIsRead() {
        let events = transcriptEvents([#"{"type":"thinking_level_change","id":"t","thinkingLevel":"off","thinkingVisible":false}"#],
                                      parser: DesertAntTranscriptParser())
        var off = ChatSettings()
        off.thinking = false
        #expect(events.contains(.chatSettings(off)))
        #expect(DesertAntPlugin().commands(for: .thinking(false), from: ChatSettings()) == ["/think off"])
    }

    @Test func startersFitTheFolder() {
        let skills: Set = ["summarize", "proofread", "tighten", "outline", "explain", "review"]
        var s = ChatSettings()
        s.workspaceKind = "code"
        #expect(ChatStarter.starters(skills: skills, settings: s).map(\.draft) == ["/explain @", "/review ", "/summarize @"])
        s.workspaceKind = "writing"
        #expect(ChatStarter.starters(skills: skills, settings: s).count == 4)
        s.hasFolder = false
        #expect(ChatStarter.starters(skills: skills, settings: s).map(\.skill) == ["outline"])
        // An older CLI has no skills, so there's nothing to offer.
        #expect(ChatStarter.starters(skills: ["model"], settings: ChatSettings()).isEmpty)
    }
}

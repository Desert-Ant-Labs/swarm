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
        #expect(events.last == .event("Interrupted", id: "r4"))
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
        #expect(web.summary == "Fetch https://desertant.com")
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
        #expect(DesertAntPlugin.status(ofWorking: "── ⠙ Working · reading · 1s ──") == "Reading… 1s")
        #expect(DesertAntPlugin.status(ofWorking: "── ⠸ Working · 1m 12s · 1.4k tokens ──") == "⠸ Working · 1m 12s · 1.4k tokens")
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

    @Test func onlyPlainModelIdsGoIntoScripts() {
        #expect(DesertAntDownloads.isPlain("qwen3.5-4b"))
        #expect(!DesertAntDownloads.isPlain("a'; rm -rf ~"))
        #expect(!DesertAntDownloads.isPlain("--standard"))
        #expect(!DesertAntDownloads.isPlain(""))
    }
}

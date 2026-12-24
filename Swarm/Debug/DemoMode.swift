import SwiftUI
#if DEBUG

/// Made-up sessions and a conversation for screenshots, launched with SWARM_DEMO=1. The app
/// makes no SSH connections in demo mode. On the Mac the demo shares the real app's settings,
/// so it saves them first and puts them back when it quits or on the next launch after a crash.
@MainActor
enum DemoMode {
    nonisolated static var isOn: Bool { DebugFlag.demo.isSet }

    static let host = Host(name: "mac", address: "mac", user: "you")
    /// A second machine, a Mac mini, for agents that run while the laptop is away.
    static let mini = Host(name: "mini", address: "mini", user: "you")

    /// The session the screenshots open.
    static let mainSession = TmuxSession.id(host: host.name, socket: nil, name: "web-app")

    // MARK: - Sessions

    static func apply(to model: AppModel) {
        #if os(macOS)
        saveSettings()
        #endif
        model.hosts.hosts = [host, mini]
        model.hosts.defaultHostName = host.name
        let now = Date.now
        func session(_ name: String, _ command: String, on machine: Host = host, minutesAgo: Double, tail: [String], branch: String? = nil) -> TmuxSession {
            var s = TmuxSession(host: machine.name, socket: nil, name: name, windows: 1, attached: false,
                                activity: now.addingTimeInterval(-minutesAgo * 60), created: now.addingTimeInterval(-86_400),
                                command: command, path: "/Users/you/Developer/\(name)", tail: tail, branch: branch)
            s.readScreen()
            return s
        }
        let sessions = [
            session("web-app", "claude", minutesAgo: 2, tail: DebugFlag.demoQuestions.isSet ? question : idle, branch: "dark-mode"),
            antSession(session("launch-post", "desertant", minutesAgo: 5, tail: DebugFlag.demoQuestions.isSet || DebugFlag.demoApproval.isSet ? antApproval : antIdle)),
            session("api", "codex", on: mini, minutesAgo: 0, tail: working("Running the integration tests")),
            session("ios-app", "agy", minutesAgo: 1, tail: idle),
            session("paper-notes", "claude", minutesAgo: 40, tail: idle),
            session("benchmarks", "zsh", on: mini, minutesAgo: 12, tail: ["$ "]),
            session("docs", "claude", minutesAgo: 180, tail: idle),
        ]
        let marks = model.sessions.marks
        marks.showDemo(order: sessions.map(\.id),
                       tags: [sessions[0].id: .blue, sessions[2].id: .blue, sessions[3].id: .blue, sessions[6].id: .blue],
                       icons: [sessions[0].id: "globe", sessions[1].id: "megaphone", sessions[2].id: "server.rack", sessions[3].id: "iphone"],
                       groups: [sessions[4].id: "Research", sessions[5].id: "Research"])
        model.sessions.showDemo(sessions)
        // Selected, the session covers the list on iPhone; the list shot asks for the list instead.
        if !DebugFlag.listOpen.isSet { model.selectedID = mainSession }
        if let t = unreadFrom { marks.readUpTo[mainSession] = t }
        model.isRestoringSelection = false
    }

    /// A Desert Ant chat, found by the scan as `da chat` with its conversation.
    private static func antSession(_ s: TmuxSession) -> TmuxSession {
        var s = s
        s.run = AgentRun(kind: AgentKind("desert-ant"), pid: 4242, conversation: "7c2a91d04e5b", status: "", pane: "%9",
                         name: nil, title: nil, lastMessage: .now)
        s.readScreen()
        return s
    }

    /// `da chat` waiting for the next message.
    private static let antIdle = [
        "  ────────────────────────────────────────────────────────────",
        "  ❯ Message Qwen4 35B-A3B, or / for commands...",
        "  ────────────────────────────────────────────────────────────",
        "  Qwen4 35B-A3B (Silver) · launch-post (rw) · web · 6.2K/64K ctx",
    ]

    /// The models the demo Mac fits, two on it, as `da models` lists them.
    nonisolated static let antModels = [
        AgentModel(id: "qwen4-35b-a3b", name: "Qwen4 35B-A3B", detail: "21.3 GB", onMachine: true),
        AgentModel(id: "gemma-4-e4b", name: "Gemma 4 E4B", detail: "5.1 GB", onMachine: true),
        AgentModel(id: "muse-glimmer-1.5", name: "Muse Glimmer 1.5", detail: "17.44 GB"),
        AgentModel(id: "diffusiongemma-26b", name: "DiffusionGemma 26B", detail: "11.37 GB"),
        AgentModel(id: "inkling-2-mini", name: "Inkling-2-Mini", detail: "12.37 GB"),
        AgentModel(id: "qwen3.5-9b", name: "Qwen3.5 9B", detail: "4.89 GB"),
        AgentModel(id: "qwen3.5-4b", name: "Qwen3.5 4B", detail: "2.3 GB"),
        AgentModel(id: "ministral-3-3b", name: "Ministral 3 3B", detail: "1.84 GB"),
    ]

    static var modelLocation = ModelLocation(
        free: 24_800_000_000, used: 26_400_000_000, mainFree: 24_800_000_000,
        drives: [.init(path: "/Volumes/Data", free: 1_400_000_000_000), .init(path: "/Volumes/Backup", free: 212_000_000_000)])

    /// One download partway, one that failed.
    nonisolated static let antDownloads = [
        "qwen3.5-9b": ModelDownload(model: "qwen3.5-9b", state: .downloading, completed: 3_120_000_000, total: 4_890_000_000),
        "inkling-2-mini": ModelDownload(model: "inkling-2-mini", state: .failed, error: "Not enough free space on mac: 12.37 GB needed, 8.2 GB free."),
    ]

    /// `da chat` asking before an edit: with v1.2's choices when `demoApproval` is set, or
    /// "lock" for a locked line's, "protect" for a protected file's, "run" for a risky command's,
    /// "cmd" for a safe one's, or "web" for a page read.
    private static var antApproval: [String] {
        switch DebugFlag.demoApproval.value {
        case "lock": Array(antEdit.dropLast()) + ["  y override lock once  ·  d full diff  ·  n no (keep locked)  ›"]
        case "protect": ["? Edit Package.swift (+1 line)",
                         "  ! Protected path (manifest): 'Package.swift' always asks for explicit confirmation.",
                         "     ...", "  12   ]", "  13 + let strict = true",
                         "  y edit once  ·  d full diff  ·  n no  ›"]
        case "run": ["? Run swift test && rm -rf .build",
                     "  ! Uses shell syntax, chaining, redirection, or quotes. Confirm one time carefully.",
                     "  y run once  ·  n no  ›"]
        case "cmd": ["? Run swift test --parallel",
                     "  y yes  ·  a yes to run:swift test for this session  ·  p always allow in project  ·  n no  ›"]
        case "web": ["  ● web_search(query=\"Desert Ant SDK docs\")  410ms", "? Fetch https://desertant.com/docs/",
                     "  y yes  ·  a yes to desertant.com for this session  ·  p always allow in project  ·  w always allow web  ·  n no  ›"]
        case .some: Array(antEdit.dropLast()) + ["  y yes  ·  a yes to post.md for this session  ·  p always allow in project  ·  d full diff  ·  n no  ›"]
        case nil: antEdit
        }
    }

    private static let antEdit = [
        "  ● workspace_read_file(path=\"post.md\")  2ms",
        "    └ post.md (3 KB)",
        "? Edit post.md (+3 -2 lines)",
        "     ...",
        "   3 - Our models are fast. They are really fast, faster than the generic runtimes most apps use today.",
        "   3 + Our 18 specialized models run up to 3x faster than generic runtimes, on the device.",
        "   4 +",
        "   5 + A €2,000 Mac mini runs Qwen4 at 689 tok/s, 1.7x llama.cpp.",
        "  y yes  ·  a yes to post.md for this session  ·  n no  ›",
    ]

    /// Two questions asked together, the first open.
    private static let question = [
        "────────────────────────────────────────────────────────────",
        " ←  ☐ Migration  ☐ Default  ✔ Submit  →",
        "",
        "Should the migration copy each browser's saved theme to the account on first sign-in?",
        "",
        "❯ 1. Copy it (Recommended)",
        "     The theme people picked carries over.",
        "  2. Start from System",
        "     Everyone starts on the default once.",
        "  3. Type something.",
        "────────────────────────────────────────────────────────────",
        "  4. Chat about this",
        "",
        "Enter to select · ↑/↓ to navigate · Esc to cancel",
    ]

    private static let idle = ["╭────────────────────────────────────────╮", "│ >                                      │",
                               "╰────────────────────────────────────────╯", "  ⏵⏵ accept edits on"]
    private static func working(_ what: String) -> [String] {
        ["⏺ Running the integration tests against the staging database.", "", "✻ \(what)… (esc to interrupt)"] + idle
    }

    // MARK: - Conversation

    /// The usage a demo chat shows under its composer: a Desert Ant chat's context, capped by
    /// the Mac's memory.
    static func usage(for agent: any AgentPlugin) -> SessionUsage? {
        guard agent.kind == AgentKind("desert-ant") else { return nil }
        var usage = SessionUsage(model: "Qwen4 35B-A3B", effort: "Silver", contextPercent: 9, limits: [], onAPIKey: false)
        usage.contextTokens = "6.2K of 64K"
        usage.contextNote = DesertAntTranscripts.contextNote(window: 65536, max: 262_144,
            note: "At 256K tokens the model and its context cache need 30.1GB, more than the 26.8GB of available GPU memory.")
        return usage
    }

    /// The settings a demo Desert Ant chat reports: web on, two rules allowed, and auto-edit or
    /// web without asking when their flags say.
    static func chatSettings(for session: TmuxSession) -> ChatSettings? {
        guard session.run?.kind == AgentKind("desert-ant") else { return nil }
        var s = ChatSettings()
        s.web = true
        s.webAlways = DebugFlag.demoWebAlways.isSet
        s.autoEdit = DebugFlag.demoAutoEdit.isSet ? .project : .off
        s.mode = DebugFlag.demoMode.value.flatMap(ChatSettings.Mode.init) ?? (DebugFlag.demoAutoEdit.isSet ? .autoEdit : .ask)
        s.allowRules = ["edit:docs/*.md", "git:stage", "web:docs.swift.org"]
        s.contextMode = "auto"
        s.tools = true
        s.temperature = 0.6
        s.writable = true
        s.hasFolder = DebugFlag.demoNewChat.value != "nofolder"
        s.thinking = true
        s.maxContext = 262_144
        s.workspaceKind = "writing"
        s.protectedPaths = ["pricing.md", "chapters/final/**"]
        return s
    }

    /// The transcript a demo session shows, in Claude Code's format.
    static func transcript(for session: TmuxSession) -> String {
        if session.run?.kind == AgentKind("desert-ant") { return DebugFlag.demoNewChat.isSet ? "" : antChat }
        return session.id == mainSession ? webApp : short(for: session.name)
    }

    /// A second turn that ended early, for the demo's stop flag.
    private static func stoppedTurn(at: (Double) -> String) -> [[String: Any]] {
        guard let kind = DebugFlag.demoTurnStop.value else { return [] }
        var end: [String: Any] = ["type": "turn_end", "id": "s_3", "timestamp": at(60), "turnId": "t2", "stopReason": "stopped",
                                  "usage": ["contextUsed": 6900, "contextWindow": 65536]]
        switch kind {
        case "thinking": end["error"] = "Generation stopped: repetition loop detected while thinking."
        case "limit": end["stopReason"] = "length"
        case "full": end["stopReason"] = "length"; end["usage"] = ["contextUsed": 65300, "contextWindow": 65536]
        default: break
        }
        return [["type": "user", "id": "s_1", "timestamp": at(50), "turnId": "t2", "text": "Now draft a title and three alternatives."], end]
    }

    static var pastChats: [PastChat] {
        func chat(_ id: String, _ title: String, _ folder: String, hours: Double) -> PastChat {
            PastChat(id: id, title: title, folder: "/Users/you/Developer/\(folder)", date: .now.addingTimeInterval(-hours * 3600))
        }
        return [
            chat("a1", "Write three openings for the launch post, the first with a number in it", "launch-post", hours: 3),
            chat("a2", "Which benchmarks does the post still miss?", "launch-post", hours: 27),
            chat("a3", "Explain how the theme is saved", "web-app", hours: 50),
            chat("a4", "Rename the settings route and its tests", "web-app", hours: 96),
        ]
    }

    static var scheduledTasks: [ScheduledTask] {
        let now = Date.now.timeIntervalSince1970
        return [
            ScheduledTask(id: "job_1", name: "Sum up what changed in this folder since yesterday", prompt: "Sum up what changed in this folder since yesterday, in five bullets at most.",
                          scheduleSummary: "Weekdays at 09:00", dir: "/Users/you/Developer/launch-post", readOnly: true, enabled: true,
                          nextRunAt: now + 58_000, lastRunAt: now - 26_000, lastStatus: "ok", lastSummary: "Two files changed."),
            ScheduledTask(id: "job_2", name: "Check the notes for open to-dos", prompt: "Check the notes for open to-dos.",
                          scheduleSummary: "Every hour", dir: "/Users/you/Developer/launch-post", readOnly: true, enabled: true, running: true),
            ScheduledTask(id: "job_3", name: "Draft the weekly update", prompt: "Draft the weekly update in update.md.",
                          scheduleSummary: "Fridays at 16:00", dir: "/Users/you/Developer/launch-post", readOnly: false, enabled: false),
        ]
    }

    static var scheduledRuns: [ScheduledRun] {
        let now = Date.now.timeIntervalSince1970
        return [
            ScheduledRun(runId: "r1", startedAt: now - 26_000, status: "ok", output: "Two files changed: **post.md** has a new intro, and **bench.md** two new rows."),
            ScheduledRun(runId: "r2", startedAt: now - 112_400, status: "error", output: "", error: "Not enough free memory for the model."),
        ]
    }

    /// The skills a new demo chat offers.
    nonisolated static let antCommands = ["summarize", "proofread", "tighten", "outline", "explain", "review", "sessions", "cron"].map { SlashCommand(name: $0, detail: "") }

    /// A `da chat` turn as the CLI writes it: thinking, two reads, an approved edit and the reply.
    private static var antChat: String {
        let start = Date.now.addingTimeInterval(-240)
        var n = 0
        func at(_ s: Double) -> String { start.addingTimeInterval(s).ISO8601Format() }
        func id() -> String { n += 1; return "r_\(n)" }
        let diff = """
        ...
         # Small models, fast
        -Our models are fast. They are really fast, faster than the generic runtimes most apps use \
        today, and they run on the device.
        +Our 18 specialized models run up to 3x faster than generic runtimes, on the device.
        +
        +A €2,000 Mac mini runs Qwen4 at 689 tok/s, 1.7x llama.cpp.
        """
        let records: [[String: Any]] = [
            ["type": "session", "id": id(), "timestamp": at(0), "cwd": "/Users/you/Developer/launch-post",
             "model": "qwen4-35b-a3b", "displayName": "Qwen4 35B-A3B", "edition": "silver", "contextWindow": 65536,
             "name": "launch-post", "pid": 4242, "sessionId": "7c2a91d04e5b", "version": 1],
            ["type": "context_compaction", "id": id(), "timestamp": at(2), "reason": "threshold",
             "tokensBefore": 26840, "tokensAfter": 3420, "droppedMessages": 14, "contextWindow": 65536,
             "summary": "## Goal\nA launch post for the kernels release.\n\n## Progress\n- Done: outline, benchmarks table\n- Next: tighten the intro",
             "readFiles": ["bench.md", "post.md"], "modifiedFiles": ["post.md"]],
            ["type": "user", "id": id(), "timestamp": at(5), "turnId": "t1",
             "text": "Tighten the intro in post.md and put in the benchmark numbers from bench.md."],
            ["type": "thinking", "id": id(), "timestamp": at(9), "turnId": "t1", "itemId": "i1",
             "text": "The intro says fast three times without a number. Read both files, then replace the intro with the two numbers that matter most."],
            ["type": "assistant", "id": id(), "timestamp": at(9), "turnId": "t1", "itemId": "i3", "text": "Let me read both files first."],
            ["type": "tool_call", "id": id(), "timestamp": at(10), "turnId": "t1", "callId": "c1",
             "tool": "workspace_read_file", "arguments": ["path": "post.md"]],
            ["type": "tool_result", "id": id(), "timestamp": at(10), "turnId": "t1", "callId": "c1",
             "tool": "workspace_read_file", "text": "post.md (3 KB)", "isError": false, "declined": false],
            ["type": "tool_call", "id": id(), "timestamp": at(11), "turnId": "t1", "callId": "c2",
             "tool": "workspace_read_file", "arguments": ["path": "bench.md"]],
            ["type": "tool_result", "id": id(), "timestamp": at(11), "turnId": "t1", "callId": "c2",
             "tool": "workspace_read_file", "text": "bench.md (1 KB)", "isError": false, "declined": false],
            ["type": "thinking", "id": id(), "timestamp": at(17), "turnId": "t1", "itemId": "i4",
             "text": """
             The intro makes one claim three ways and never backs it up. bench.md has eleven rows, and most readers need two of them.

             The first is the range across the specialized models, up to 3x. That's the broad claim, so it goes in the opening line, with "on the device" next to it because that's what makes it surprising.

             The second is the one people will repeat: Qwen4 on a Mac mini at 689 tok/s. It names a machine and a price, so anyone can check it. The comparison with llama.cpp belongs in the same line.

             The memory rows are useful, but they answer a question nobody has asked yet at this point in the post. I'll leave them for the section further down.
             """],
            ["type": "assistant", "id": id(), "timestamp": at(17), "turnId": "t1", "itemId": "i5", "text": "Now the intro, with the two numbers that matter:"],
            ["type": "tool_call", "id": id(), "timestamp": at(18), "turnId": "t1", "callId": "c3",
             "tool": "workspace_edit_file", "arguments": ["path": "post.md", "start_line": 3, "end_line": 4,
                                                          "new_text": "Our 18 specialized models run up to 3x faster than generic runtimes, on the device."]],
            ["type": "approval_request", "id": id(), "timestamp": at(18), "turnId": "t1", "callId": "c3", "approvalId": "a1",
             "tool": "workspace_edit_file", "kind": "write", "prompt": "? Edit post.md (+3 -2 lines)", "diff": diff],
            ["type": "approval_response", "id": id(), "timestamp": at(31), "turnId": "t1", "callId": "c3", "approvalId": "a1",
             "tool": "workspace_edit_file", "decision": "once", "key": "y"],
            ["type": "tool_result", "id": id(), "timestamp": at(31), "turnId": "t1", "callId": "c3",
             "tool": "workspace_edit_file", "text": "edited post.md (+3 -2 lines)", "isError": false, "declined": false,
             "edit": ["path": "post.md", "startLine": 3, "endLine": 5, "addedLines": 3, "removedLines": 2, "diff": diff]],
            ["type": "assistant", "id": id(), "timestamp": at(36), "turnId": "t1", "itemId": "i2",
             "text": "The intro now leads with the numbers:\n\n- **3x faster** than generic runtimes, across 18 specialized models\n- **689 tok/s** for Qwen4 on a €2,000 Mac mini, 1.7x llama.cpp\n\nI left the rest of the post as it was."],
            ["type": "turn_end", "id": id(), "timestamp": at(37), "turnId": "t1", "stopReason": "done",
             "usage": ["contextUsed": 6200, "contextWindow": 65536]],
        ] + stoppedTurn(at: at)
        return records.compactMap { try? JSONSerialization.data(withJSONObject: $0) }
            .compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    private static var webApp: String {
        var lines: [[String: Any]] = []
        var n = 0
        func id() -> String { n += 1; return "demo-\(n)" }
        func user(_ text: String) { lines.append(["type": "user", "uuid": id(), "message": ["role": "user", "content": text]]) }
        func say(_ text: String) {
            lines.append(["type": "assistant", "uuid": id(), "message": ["role": "assistant", "model": "claude-opus-5-5", "id": id(),
                                                                       "content": [["type": "text", "text": text]]]])
        }
        func tool(_ name: String, _ input: [String: Any], result: String) {
            let tid = "toolu_" + id()
            lines.append(["type": "assistant", "uuid": id(), "message": ["role": "assistant", "model": "claude-opus-5-5", "id": id(),
                                                                       "content": [["type": "tool_use", "id": tid, "name": name, "input": input]]]])
            lines.append(["type": "user", "uuid": id(), "message": ["role": "user",
                                                                  "content": [["type": "tool_result", "tool_use_id": tid, "content": result, "is_error": false]]]])
        }

        user("Why does the billing page flash white before it loads?")
        say("Reading the billing page and its loader.")
        tool("Read", ["file_path": "/Users/you/Developer/web-app/src/billing/BillingPage.tsx"], result: "export function BillingPage() {\n  …\n}")
        tool("Grep", ["pattern": "Suspense", "path": "src"], result: "src/App.tsx:14\nsrc/billing/BillingPage.tsx:8")
        say("""
        The page renders an empty `<Suspense>` fallback with a white background while the invoices load. The rest of the app uses the shared skeleton, which takes the theme's background color.

        I'll swap the fallback for `<PageSkeleton />`, so the page keeps its background and shows the layout while it loads.
        """)
        tool("Edit", ["file_path": "/Users/you/Developer/web-app/src/billing/BillingPage.tsx",
                      "old_string": "<Suspense fallback={<div />}>",
                      "new_string": "<Suspense fallback={<PageSkeleton />}>"],
             result: "The file has been updated.")
        tool("Bash", ["command": "npm test -- billing", "description": "Run the billing tests"], result: "Tests: 8 passed, 8 total")
        say("Fixed. The billing page now shows the skeleton in the theme's background color, and all 8 billing tests pass.")
        user("The settings page needs a dark mode toggle. Follow the system setting by default.")
        say("I'll add a theme setting with three choices: System, Light and Dark. Reading the settings page first.")
        tool("Read", ["file_path": "/Users/you/Developer/web-app/src/settings/SettingsPage.tsx"], result: "export function SettingsPage() {\n  …\n}")
        tool("Grep", ["pattern": "prefers-color-scheme", "path": "src"], result: "src/theme/tokens.css:12")
        tool("Edit", ["file_path": "/Users/you/Developer/web-app/src/settings/ThemePicker.tsx",
                      "old_string": "export const themes = [\"light\", \"dark\"] as const",
                      "new_string": "export const themes = [\"system\", \"light\", \"dark\"] as const\nexport const defaultTheme = \"system\""],
             result: "The file has been updated.")
        tool("Bash", ["command": "npm test -- settings", "description": "Run the settings tests"], result: "Tests: 13 passed, 13 total")
        say("""
        The toggle is in. Settings › Appearance now has three choices:

        - **System** follows the operating system, and is the default.
        - **Light** and **Dark** override it, and the choice is saved per browser.

        The picker reads the system setting through a media query, so switching the system theme updates the page at once:

        ```ts
        const prefersDark = matchMedia("(prefers-color-scheme: dark)")
        prefersDark.addEventListener("change", applyTheme)
        ```

        All 13 settings tests pass. Shall I open a pull request?
        """)
        user("Yes, open the pull request.")
        tool("Bash", ["command": "gh pr create --fill", "description": "Open the pull request"], result: "https://github.com/you/web-app/pull/128")
        say("Opened [#128](https://github.com/you/web-app/pull/128): Dark mode toggle in Settings, following the system by default.")
        if DebugFlag.demoQuestions.isSet {
            user("Add the theme to the account settings too.")
            let checkpoint = "Where should the theme be saved? localStorage keeps it per browser. The account keeps it across devices but needs a migration."
            let scope = "Should the dark theme also cover the marketing pages?"
            tool("AskUserQuestion", ["questions": [
                ["question": checkpoint, "header": "Storage", "multiSelect": false, "options": [
                    ["label": "Account (Recommended)", "description": "Follows you across devices."],
                    ["label": "localStorage", "description": "No migration."]]],
                ["question": scope, "header": "Scope", "multiSelect": false, "options": [
                    ["label": "App only (Recommended)", "description": "Marketing keeps its light design."],
                    ["label": "Everywhere", "description": "One theme for every page."]]]]],
                 result: "Your questions have been answered: \"\(checkpoint)\"=\"Account (Recommended)\", \"\(scope)\"=\"Keep marketing light, but match the footer.\". You can now continue with these answers in mind.")
            say("Saving the theme on the account, with a migration for the new column.")
        }
        if let path = DebugFlag.demoReply.value, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            user("How did the run go?")
            // As another session's report, the way it arrives, framing and all.
            lines.append(["type": "user", "uuid": id(), "isMeta": true, "message": ["role": "user", "content":
                "Another Claude session sent a message:\n<cross-session-message from=\"uds:/tmp/demo.sock\" from-name=\"gpu-kernels\">\n"
                + text + "\n</cross-session-message>"]])
        }
        // A minute apart, the last just now, so the unread line has times to go by.
        let start = Date.now.addingTimeInterval(-60 * Double(lines.count))
        for i in lines.indices {
            lines[i]["timestamp"] = start.addingTimeInterval(60 * Double(i)).ISO8601Format()
        }
        return lines.compactMap { try? JSONSerialization.data(withJSONObject: $0) }
            .compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    /// With `SWARM_DEMO_UNREAD`, the main session opens unread from halfway down its messages.
    static var unreadFrom: Double? {
        guard DebugFlag.demoUnread.isSet else { return nil }
        let count = webApp.split(separator: "\n").count
        return Date.now.addingTimeInterval(-60 * Double(count) / 2).timeIntervalSince1970
    }

    private static func short(for name: String) -> String {
        let pairs: [(String, String)] = [
            ("Summarize what changed in the release branch.", "The release branch adds offline sync, fixes two crashes on launch, and updates the onboarding screens."),
        ]
        return pairs.enumerated().flatMap { i, pair -> [String] in
            [["type": "user", "uuid": "\(name)-u\(i)", "message": ["role": "user", "content": pair.0]],
             ["type": "assistant", "uuid": "\(name)-a\(i)", "message": ["role": "assistant", "model": "claude-opus-5-5", "id": "\(name)-m\(i)",
                                                                       "content": [["type": "text", "text": pair.1]]]]]
                .compactMap { try? JSONSerialization.data(withJSONObject: $0) }.compactMap { String(data: $0, encoding: .utf8) }
        }.joined(separator: "\n")
    }

    /// The screen a demo conversation reads, as its session's tail.
    static func screen(for session: TmuxSession) -> [String] { session.tail }

    // MARK: - Settings on the Mac

    #if os(macOS)
    private static var backup: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Swarm/settings-before-demo.plist")
    }

    /// Saves the real app's settings to a file, and puts them back when the demo quits.
    private static func saveSettings() {
        guard let id = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: id) else { return }
        try? FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: backup.path) {
            (domain as NSDictionary).write(to: backup, atomically: true)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { restoreSettings() }
        }
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { restoreSettings() }
            exit(0)
        }
        source.resume()
        termination = source
    }

    private static var termination: DispatchSourceSignal?

    /// Puts the settings saved before a demo back; run at every launch outside demo mode too.
    static func restoreSettings() {
        guard let id = Bundle.main.bundleIdentifier,
              let saved = NSDictionary(contentsOf: backup) as? [String: Any] else { return }
        UserDefaults.standard.setPersistentDomain(saved, forName: id)
        UserDefaults.standard.synchronize()
        try? FileManager.default.removeItem(at: backup)
    }
    #endif
}
#endif

#if DEBUG
/// The demo's files: the web-app and launch-post folders, read by the file browser and panes in demo mode.
enum DemoFiles {
    /// When every demo file was last changed, the same each time it's asked so none looks changed.
    static let modified = Date.now.addingTimeInterval(-3600)

    static let root = "/Users/you/Developer/web-app"
    static let launchPost = "/Users/you/Developer/launch-post"

    private static let folders: [String: [String]] = [
        root: ["docs/", "src/", "tests/", "package.json", "README.md", "tsconfig.json"],
        root + "/docs": ["design.md", "release-notes.md", "walkthrough.mp4"],
        root + "/src": ["settings/", "theme/", "App.tsx", "main.tsx"],
        root + "/src/settings": ["SettingsPage.tsx", "ThemePicker.tsx"],
        root + "/src/theme": ["tokens.css"],
        root + "/tests": ["ThemePicker.test.tsx"],
        launchPost: ["post.md", "bench.md", "checklist.md"],
    ]

    static func list(_ path: String) -> [RemoteEntry] {
        let folder = path.hasSuffix("/") ? String(path.dropLast()) : path
        return (folders[folder] ?? []).map { name in
            let dir = name.hasSuffix("/")
            let clean = dir ? String(name.dropLast()) : name
            return RemoteEntry(name: clean, path: folder + "/" + clean, isDirectory: dir,
                               size: UInt64(read(folder + "/" + clean)?.utf8.count ?? 2048),
                               modified: Date.now.addingTimeInterval(-Double(clean.count) * 900))
        }
    }

    /// A file's bytes written to `url`: the demo video from `SWARM_DEMO_VIDEO`, a local file
    /// path, and any other file's made-up text.
    static func download(_ path: String, to url: URL) throws {
        if FileKind(name: path) == .video {
            guard let source = DebugFlag.demoVideo.value else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: source), to: url)
        } else {
            try Data((read(path) ?? "").utf8).write(to: url)
        }
    }

    static func read(_ path: String) -> String? {
        switch (path as NSString).lastPathComponent {
        case "README.md": readme
        case "design.md": design
        case "package.json": #"{ "name": "web-app", "version": "2.4.0", "scripts": { "dev": "vite", "test": "vitest" } }"#
        case "ThemePicker.tsx": themePicker
        case "post.md": post
        case "checklist.md": checklist
        case "bench.md": bench
        default: "// \((path as NSString).lastPathComponent)\n"
        }
    }

    private static let readme = """
    ---
    status: active
    owner: web team
    ---

    # Web app

    The customer dashboard: accounts, billing, and settings, in one React app.

    ## Getting started

    1. Install the dependencies.
    2. Start the dev server, which reloads on every save.

    ```sh
    npm install
    npm run dev
    ```

    ## Theme

    Settings › Appearance offers **System**, **Light**, and **Dark**. System follows the operating system and is the default.

    | Setting | Saved in | Default |
    | --- | --- | --- |
    | Theme | localStorage | System |
    | Language | account | English |

    > Run `npm test` before every pull request. The settings tests take 3s.
    """

    /// The post as Desert Ant left it in the demo chat.
    private static let post = """
    # Small models, fast

    Our 18 specialized models run up to 3x faster than generic runtimes, on the device.

    A €2,000 Mac mini runs Qwen4 at 689 tok/s, 1.7x llama.cpp.

    ## Models to try

    - **Voz** transcribes a recording on the device.
    - **Redact** replaces names, emails, and numbers with placeholders.

    Every model runs offline, with no API key and no cost per token.
    """

    static let versions = [
        FileVersion(id: "edit_2", summary: "edited post.md (+2 lines)", at: .now.addingTimeInterval(-600)),
        FileVersion(id: "edit_1", summary: "edited post.md (+1 line, -3 lines)", at: .now.addingTimeInterval(-90000)),
    ]
    static var versionText: String {
        post.replacingOccurrences(of: "## Models to try", with: "## Try these models").replacingOccurrences(of: "Every model runs offline", with: "All of them run offline")
    }

    private static let checklist = """
    # Launch checklist

    Everything the post needs before it goes out, in *one* place. Run `swift test` first.

    ## Before launch

    - [x] Tighten the intro
    - [x] Put in the benchmark numbers
    - [ ] Check the **model pages** link back to the [post](https://desertant.com)
      - [ ] Voz
      - [ ] Redact
    - [ ] Read it out loud

    ## On the day

    1. Publish the post
    2. Update the model cards
    3. Send the release notes

    > Plain words. Numbers, ***not*** adjectives.

    ```sh
    swift test && scripts/publish.sh
    ```
    """

    private static let bench = """
    # Benchmarks

    Qwen4 35B-A3B, 512 tokens out, on the same Mac mini.

    | Runtime | Tokens per second |
    | --- | --- |
    | Desert Ant | 689 |
    | llama.cpp | 405 |
    """

    private static let design = """
    # Dark mode

    ## Goals

    - Follow the system setting by default.
    - Let people override it per browser.
    - Keep contrast at 4.5:1 or better for body text.

    ## Tokens

    Every color comes from `tokens.css`, with a light and a dark value for each token.
    """

    private static let themePicker = """
    import { useEffect, useState } from "react"

    export const themes = ["system", "light", "dark"] as const
    export const defaultTheme = "system"

    export function ThemePicker() {
      const [theme, setTheme] = useState(localStorage.theme ?? defaultTheme)
      useEffect(() => applyTheme(theme), [theme])
      return (
        <select value={theme} onChange={e => setTheme(e.target.value)}>
          {themes.map(t => <option key={t}>{t}</option>)}
        </select>
      )
    }
    """
}
#endif

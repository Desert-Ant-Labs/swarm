import Foundation

/// `da chat`'s conversation: one JSONL file per chat in
/// `~/.cache/desert-ant/sessions/--<folder>--/<time>_<id>.jsonl`, written a record at a time as
/// the turn goes. Its `session` header, and a `session_info` record on resume, carry the pid of
/// the process writing it, which is how a session's file is found: the newest naming the pid of
/// the `da chat` in the session's panes. `/new` opens a new file under the same pid.
struct DesertAntTranscripts: TranscriptSource {
    /// The newest chat file naming the pid in `$pid`, printed as its path.
    static let fileOfPid = #"""
    ls -t "$HOME"/.cache/desert-ant/sessions/*/*.jsonl 2>/dev/null | head -n 40 | while IFS= read -r f; do
      grep -q "\"pid\":$pid[,}]" "$f" 2>/dev/null && { echo "$f"; break; }
    done
    """#

    /// A `da chat` process in a process list of `pid ppid args`: `da` or `desertant`, by any path,
    /// running `chat`. Other commands of the CLI, such as `da serve`, are terminals.
    static let isChat = #"{ n = $3; sub(/.*\//, "", n) } (n == "da" || n == "desertant") && $4 == "chat""#

    static let path = #"export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH""#

    func locateScript(session: TmuxSession) -> String {
        """
        \(Self.path)
        procs() { ps -axo "$1" 2>/dev/null || ps -o "$1" 2>/dev/null; }
        panes=$(tmux \(session.tmuxFlags)list-panes -s -t \(shellQuoted("=" + session.name)) -F '#{pane_pid}' 2>/dev/null | tr '\\n' ' ')
        PS=$(procs pid=,ppid=,args=)
        pid=""
        for p in $(printf '%s\\n' "$PS" | awk '\(Self.isChat) { print $1 }'); do
          q=$p
          while [ -n "$q" ] && [ "$q" -gt 1 ]; do
            case " $panes " in *" $q "*) pid=$p; break 2 ;; esac
            q=$(printf '%s\\n' "$PS" | awk -v p="$q" '$1 == p { print $2; exit }')
          done
        done
        [ -n "$pid" ] || exit 0
        f=$(\(Self.fileOfPid))
        [ -n "$f" ] || exit 0
        id=$(basename "$f" .jsonl); echo "${id##*_}"
        echo
        echo "$f"
        """
    }

    func makeParser() -> any TranscriptParser { DesertAntTranscriptParser() }

    /// `/sessions <id>` goes over to a saved chat's file, as `/new` does to a new one.
    func startsNewConversation(_ command: String) -> Bool {
        let words = command.split(whereSeparator: \.isWhitespace)
        return ["/new", "/clear"].contains(words.first?.lowercased()) || words.count > 1 && words[0].lowercased() == "/sessions"
    }

    func modelCommand(_ model: String) -> String? { "/model \(model)" }
    /// Silver and Standard are the model's two editions, the faster and the 4-bit. `/think` is
    /// only on or off, so the edition takes the effort's place.
    func effortCommand(_ level: String) -> String? { "/edition \(level)" }
    var effortLevels: [String] { ["silver", "standard"] }
    var effortTitle: String { "Edition" }

    /// How full the context is after the last turn, from its `turn_end` usage, with the model and
    /// edition last set. A chat has no plan limits, so the usage ring shows the context. Rejects
    /// ids that aren't plain letters, digits, `-` and `_`.
    func usage(conversation: String, on host: Host) async -> SessionUsage? {
        guard conversation.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { return nil }
        let cmd = """
        f=$(ls "$HOME"/.cache/desert-ant/sessions/*/*_\(conversation).jsonl 2>/dev/null | head -n 1)
        [ -n "$f" ] || exit 0
        grep -E '"type":"(session|model_change)"' "$f" | tail -n 1; echo @@
        tail -c 400000 "$f" | grep -E '"type":"(turn_end|context_compaction)"' | tail -n 1; echo @@
        # The newest state file of a live chat on this conversation: a crash can leave an old one.
        for s in $(ls -t \(DesertAntState.folder)/*.json 2>/dev/null); do
          p=${s##*/}; p=${p%.json}
          kill -0 "$p" 2>/dev/null && grep -q '_\(conversation)[.]jsonl"' "$s" && { tr -d '\\n' < "$s"; break; }
        done; true
        """
        let read = RemoteCommand(.script(cmd), timeout: 8, retry: .idempotent, parse: Self.usage(fromChat:))
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// The last `session` or `model_change` record and the last `turn_end`, split by an `@@` line.
    static func usage(fromChat out: String) -> SessionUsage? {
        let parts = out.components(separatedBy: "@@")
        func json(_ i: Int) -> [String: Any]? {
            guard parts.indices.contains(i) else { return nil }
            let text = parts[i].trimmingCharacters(in: .whitespacesAndNewlines)
            return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        }
        guard let model = json(0) else { return nil }
        // A compaction after the last turn leaves the context at what it kept.
        let last = json(1)
        let compacted = last?["type"] as? String == "context_compaction"
        let usage = compacted ? last : last?["usage"] as? [String: Any]
        let used = ((compacted ? usage?["tokensAfter"] : usage?["contextUsed"]) as? NSNumber)?.doubleValue
        let window = ((usage?["contextWindow"] ?? model["contextWindow"]) as? NSNumber)?.doubleValue
        // The chat's state file, from v1.1.6, counts the context live and says why it's capped.
        let state = json(2)
        func number(_ key: String) -> Double? { (state?[key] as? NSNumber)?.doubleValue }
        let liveUsed = number("contextUsed") ?? used, liveWindow = number("contextWindow") ?? window
        let context = liveUsed.flatMap { u in liveWindow.flatMap { $0 > 0 ? min(Int((u / $0 * 100).rounded()), 100) : nil } }
        var result = SessionUsage(model: state?["displayName"] as? String ?? model["displayName"] as? String ?? model["model"] as? String,
                                 effort: ((state?["edition"] ?? model["edition"]) as? String)?.capitalized,
                                 contextPercent: context, limits: [], onAPIKey: false)
        if let liveUsed, let liveWindow, liveWindow > 0 { result.contextTokens = "\(tokens(liveUsed)) of \(tokens(liveWindow))" }
        result.contextNote = contextNote(window: liveWindow, max: number("maxContextWindow"),
                                        note: state?["contextNote"] as? String)
        return result
    }

    /// "Capped at 136K of the model's 1M. …", when the chat runs the model with less context than
    /// it allows.
    static func contextNote(window: Double?, max: Double?, note: String?) -> String? {
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note: String? = trimmed.isEmpty ? nil : trimmed
        guard let window, let max, max > window else { return note }
        return ["Capped at \(tokens(window)) of the model's \(tokens(max)).", note].compactMap { $0 }.joined(separator: " ")
    }

    /// Tokens the way the chat counts them: "8.8K", "32K", "136K", "1M".
    static func tokens(_ count: Double) -> String {
        if count >= 1_048_576 {
            let m = count / 1_048_576
            return m.rounded() == m || m >= 10 ? "\(Int(m.rounded()))M" : String(format: "%.1fM", m)
        }
        if count >= 1024 {
            let k = count / 1024
            return k >= 10 ? "\(Int(k.rounded()))K" : String(format: "%.1fK", k)
        }
        return "\(Int(count))"
    }

    /// Why a reply stopped short: the conversation filled the model's context, often with a file
    /// it read, or the reply reached the most it may write.
    static func lengthStop(_ usage: [String: Any]?) -> String {
        guard let window = filledContext(usage) else { return "The reply reached its token limit" }
        return "The reply stopped: the conversation filled the \(tokens(Double(window))) context"
    }

    /// The context's size when the conversation filled it, else nil.
    static func filledContext(_ usage: [String: Any]?) -> Int? {
        func number(_ key: String) -> Int? { (usage?[key] as? NSNumber)?.intValue }
        guard let used = number("contextUsed") ?? number("promptTokens"), let window = number("contextWindow"),
              window > 0, used + 1024 >= window else { return nil }
        return window
    }

    /// The files that went with a message, by `/file` or named with `@`, as the chat attached them: "Attached notes.md, lines
    /// 1–14". Cut short means the model didn't get all of it.
    static func attached(_ mentions: [[String: Any]]) -> String? {
        let files = mentions.compactMap { m -> String? in
            guard let path = m["path"] as? String else { return nil }
            var words = (path as NSString).lastPathComponent
            if m["heading"] is String, let range = m["lineRange"] as? String {
                words += ", lines " + range.replacing("L", with: "").replacing("-", with: "–")
            }
            return words + (m["truncated"] as? Bool == true ? ", cut short" : "")
        }
        return files.isEmpty ? nil : "Attached " + files.joined(separator: " · ")
    }

    /// "Compacted from 27K to 3.4K tokens", or plainer from a `da` that didn't count.
    static func compactionTitle(_ d: [String: Any]) -> String {
        let manual = d["reason"] as? String == "manual"
        guard let before = (d["tokensBefore"] as? NSNumber)?.intValue, let after = (d["tokensAfter"] as? NSNumber)?.intValue else {
            return manual ? "Compacted the context" : "Compacted the context to fit"
        }
        return "Compacted from \(tokens(before)) to \(tokens(after)) tokens"
    }

    /// The summary the chat goes on from, its file lists as plain lines rather than the tags the
    /// model reads them in.
    static func compaction(_ d: [String: Any]) -> String {
        var summary = (d["summary"] as? String ?? "")
            .replacing(#/<(read|modified)-files>[\s\S]*?</\1-files>/#, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        func files(_ key: String, _ label: String) -> String? {
            guard let list = d[key] as? [String], !list.isEmpty else { return nil }
            return "**\(label):** " + list.map { "`\($0)`" }.joined(separator: ", ")
        }
        let lists = [files("readFiles", "Read"), files("modifiedFiles", "Changed")].compactMap { $0 }
        if !lists.isEmpty { summary += (summary.isEmpty ? "" : "\n\n") + lists.joined(separator: "  \n") }
        if let dropped = (d["droppedMessages"] as? NSNumber)?.intValue, dropped > 0 {
            summary += "\n\n_\(dropped == 1 ? "1 earlier message" : "\(dropped) earlier messages") folded into this summary._"
        }
        return summary.isEmpty ? "The chat kept no summary." : summary
    }

    private static func tokens(_ n: Int) -> String {
        n < 1000 ? "\(n)" : String(format: n < 10_000 ? "%.1fK" : "%.0fK", Double(n) / 1000).replacingOccurrences(of: ".0K", with: "K")
    }

    /// The chat's slash commands, from `da chat --list-commands --json`.
    func commands(project: String, on host: Host) async -> [SlashCommand] {
        let cmd = "\(Self.path)\nda chat --list-commands --json 2>/dev/null"
        let read = RemoteCommand(.script(cmd), timeout: 10, retry: .idempotent, parse: Self.commands(in:))
        return (try? await ConnectionPool.shared.run(read, on: host)) ?? []
    }

    static func commands(in json: String) -> [SlashCommand] {
        guard let d = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let list = d["commands"] as? [[String: Any]] else { return [] }
        let built = list.compactMap { c -> SlashCommand? in
            guard let name = c["name"] as? String else { return nil }
            let bare = name.hasPrefix("/") ? String(name.dropFirst()) : name
            return bare.isEmpty ? nil : SlashCommand(name: bare, detail: c["description"] as? String ?? "")
        }
        let skills = skills(in: d["skills"])
        let named = Set(skills.map(\.name))
        return skills + built.filter { !named.contains($0.name) }
    }

    /// The chat's skills, from `skills` in its command list or status file: each a command of its
    /// own, tagged with what it's for, or Project or Global when it's one of yours.
    static func skills(in value: Any?) -> [SlashCommand] {
        (value as? [[String: Any]] ?? []).compactMap { s in
            guard let raw = s["name"] as? String else { return nil }
            let name = raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
            guard !name.isEmpty, !name.contains(where: \.isWhitespace) else { return nil }
            let source = s["source"] as? String
            let category = s["category"] as? String
            let tag: String? = switch source {
            case "project": "Project"
            case "global": "Global"
            default: category.flatMap { ["writing": "Writing", "coding": "Coding"][$0] }
            }
            var detail = s["description"] as? String ?? ""
            if s["requiresArg"] as? Bool == true, !detail.isEmpty { detail += " …" }
            return SlashCommand(name: name, detail: detail, tag: tag)
        }
    }
}

/// Reads `da chat`'s records into the conversation. Thinking and replies arrive in pieces as
/// they're written (`thinking_delta`, `assistant_delta`), then whole, all under one `itemId`,
/// so the item grows in place. An edit's call comes a moment before its diff, which arrives with
/// the approval or the result, so the call is held until then and shown with the diff.
final class DesertAntTranscriptParser: TranscriptParser {
    private var held: [(call: ToolCall, id: String)] = []
    /// The text so far of each thought or reply still being written, by item.
    private var streaming: [String: String] = [:]
    /// A reply that is only a tool's name, which some models write before each call. The call
    /// that follows says it, so it's shown only if the turn ends without one.
    private var toolName: (text: String, id: String)?
    /// The last thing the model said, until something else follows it.
    private var said: (text: String, id: String)?

    /// Whether a message right before a step only says what comes next, "Let me check the
    /// tests": a small model writes one before most steps, which cut a turn into a dozen pieces.
    /// Longer ones may answer something, so they stay messages.
    static func isRemark(_ text: String) -> Bool { text.count <= 200 && !text.contains("\n\n") }

    /// A turn as far as undoing it goes, from its message on.
    private struct Turn {
        let id: String
        let text: String
        /// A reply since the last tool call, which is what the CLI counts as the turn's answer.
        var answered = false
        var thought = false
        /// The context was compacted during the turn, by this record.
        var compaction: (id: String, summary: String)?
        var kept = true
    }
    /// The turns read, oldest first.
    private var turns: [Turn] = []
    private var toolsOn = true

    /// Why a turn ended early, or nil when it was done.
    private static func stop(_ d: [String: Any]) -> TurnEnd.Stop? {
        switch d["stopReason"] as? String {
        case "stopped":
            // From v1.2.1 a loop the CLI stopped says so: "Generation stopped: repetition loop
            // detected while thinking."
            guard let error = d["error"] as? String, error.contains("repetition") else { return .interrupted }
            return .repeating(thinking: error.contains("thinking"))
        case "error": return .failed
        case "length": return DesertAntTranscripts.filledContext(d["usage"] as? [String: Any]) == nil ? .replyLimit : .contextFull
        default: return nil
        }
    }

    /// Whether the CLI keeps the turn that ended with `stop` in its conversation, by its own
    /// rules (`ChatREPL`, v1.2.1).
    private func keeps(_ turn: Turn, stop: TurnEnd.Stop?) -> Bool {
        switch stop {
        case nil, .replyLimit, .contextFull: true
        case .repeating: false
        case .interrupted, .failed: turn.compaction == nil && (turn.answered || !toolsOn && turn.thought)
        }
    }

    private func assistant(_ text: String, id: String, into c: TranscriptBuilder) {
        toolName = text.wholeMatch(of: /(?:workspace|web|desertant)_[a-z_]*/) == nil ? nil : (text, id)
        said = toolName == nil ? (text, id) : nil
        if toolName == nil { c.assistant(text, id: id) }
    }

    func ingest(_ line: Data, into c: TranscriptBuilder) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = d["type"] as? String else { return }
        c.lineDate((d["timestamp"] as? String).flatMap(HostScan.isoDate))
        let id = d["id"] as? String ?? UUID().uuidString
        func text(_ key: String = "text") -> String {
            (d[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch type {
        // The chat's name is the session's, which Swarm gave it, so it isn't shown as a title.
        case "session", "session_info":
            if let cwd = d["cwd"] as? String { c.workingDirectory(cwd) }
            if let on = d["toolsEnabled"] as? Bool { toolsOn = on }
            var chat = ChatSettings()
            chat.thinking = (d["thinkingLevel"] as? String).map { $0 != "off" }
            chat.web = d["webEnabled"] as? Bool
            chat.tools = d["toolsEnabled"] as? Bool
            chat.writable = (d["workspaceMode"] as? String).map { $0 != "ro" }
            if chat != ChatSettings() { c.chatSettings(chat) }
            if type == "session" { settings(d, into: c) }
        case "model_change":
            settings(d, into: c)
        case "thinking_level_change":
            var chat = ChatSettings()
            chat.thinking = (d["thinkingLevel"] as? String).map { $0 != "off" }
            if chat.thinking != nil { c.chatSettings(chat) }
        case "user":
            for a in d["attachments"] as? [[String: Any]] ?? [] where a["kind"] as? String == "image" {
                if let path = a["path"] as? String { c.imageSource(path) }
            }
            let t = text()
            // The CLI tries a turn it dropped again by sending its message again.
            if let last = turns.last, !last.kept, last.text == t {
                c.rewind(to: last.id)
                turns.removeLast()
            }
            if !t.isEmpty {
                turns.append(Turn(id: id, text: t))
                c.user(t, images: [], id: id)
            }
            if let attached = DesertAntTranscripts.attached(
                (d["attachments"] as? [[String: Any]] ?? []).filter { $0["kind"] as? String == "file" }
                    + (d["mentions"] as? [[String: Any]] ?? [])) {
                c.event(attached, id: id + "-files")
            }
        case "thinking_delta", "assistant_delta":
            guard let item = d["itemId"] as? String else { return }
            let so = streaming[item, default: ""] + (d["text"] as? String ?? "")
            streaming[item] = so
            let t = so.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            if type == "thinking_delta" { c.thinking(t, id: item) } else { assistant(t, id: item, into: c) }
        case "thinking", "assistant":
            let item = d["itemId"] as? String ?? id
            streaming[item] = nil
            let t = text()
            guard !t.isEmpty else { return }
            if !turns.isEmpty {
                if type == "thinking" { turns[turns.count - 1].thought = true } else { turns[turns.count - 1].answered = true }
            }
            if type == "thinking" {
                said = nil
                c.thinking(t, id: item)
            } else {
                assistant(t, id: item, into: c)
            }
        case "tool_call":
            toolName = nil
            if let said, Self.isRemark(said.text) { c.remark(said.text, id: said.id) }
            said = nil
            if !turns.isEmpty { turns[turns.count - 1].answered = false }
            let call = Self.call(d)
            if call.category == .edit {
                held.append((call, id))
            } else {
                c.tool(call, id: id)
            }
        case "approval_request":
            if let callID = d["callId"] as? String { release(callID, diff: d["diff"] as? String, into: c) }
        case "tool_result":
            guard let callID = d["callId"] as? String else { return }
            release(callID, diff: (d["edit"] as? [String: Any])?["diff"] as? String, into: c)
            let declined = d["declined"] as? Bool ?? false
            let t = text()
            c.toolResult(of: callID, text: declined && t.isEmpty ? "Declined" : t,
                         isError: declined || d["isError"] as? Bool == true)
        case "turn_end":
            for h in held { c.tool(h.call, id: h.id) }
            held.removeAll()
            said = nil
            streaming.removeAll()
            if let toolName { c.assistant(toolName.text, id: toolName.id) }
            toolName = nil
            let stop = Self.stop(d)
            var kept = true
            if let turn = turns.last {
                kept = keeps(turn, stop: stop)
                turns[turns.count - 1].kept = kept
                // The CLI goes back to what it had before the turn, so the summary isn't in use.
                if !kept, let made = turn.compaction {
                    c.summary(made.summary, id: made.id, title: "Compacted, then undone when the reply stopped")
                }
            }
            switch stop {
            case .interrupted: c.event("Interrupted", id: id)
            case .repeating(let thinking):
                c.event(thinking ? "Stopped: the model kept repeating itself while thinking" : "Stopped: the model kept repeating itself", id: id)
            case .failed: c.event(text("error").isEmpty ? "Error" : "Error: \(text("error"))", id: id)
            case .replyLimit, .contextFull: c.event(DesertAntTranscripts.lengthStop(d["usage"] as? [String: Any]), id: id)
            case nil: break
            }
            c.turnEnded(TurnEnd(stop: stop, kept: kept))
        case "context_compaction":
            let summary = DesertAntTranscripts.compaction(d)
            if d["turnId"] is String, !turns.isEmpty { turns[turns.count - 1].compaction = (id, summary) }
            c.summary(summary, id: id, title: DesertAntTranscripts.compactionTitle(d))
        case "history_rewind":
            // The chat takes out the last turn it kept, so the thread does too. One read before
            // this window started can't be taken out, so then a line says what happened.
            if let i = turns.lastIndex(where: \.kept) {
                c.rewind(to: turns[i].id)
                turns.removeSubrange(i...)
            } else {
                c.event(d["reason"] as? String == "retry" ? "Retried the last reply" : "Undid the last turn", id: id)
            }
        default:
            break
        }
    }

    private func settings(_ d: [String: Any], into c: TranscriptBuilder) {
        c.settings(model: d["displayName"] as? String ?? d["model"] as? String,
                   effort: (d["edition"] as? String)?.capitalized, permissions: nil)
    }

    /// Shows a held edit, with its diff when there is one.
    private func release(_ callID: String, diff: String?, into c: TranscriptBuilder) {
        guard let i = held.firstIndex(where: { $0.call.id == callID }) else { return }
        var (call, id) = held.remove(at: i)
        if let diff, case let changes = Self.changes(inDiff: diff), !changes.isEmpty { call.edits = changes }
        c.tool(call, id: id)
    }

    /// The CLI's diff as replacements: each run of lines between `...` gaps, its context and
    /// removed lines (` `, `-`) as the old text and its context and added lines (` `, `+`) as the new.
    static func changes(inDiff diff: String) -> [ToolCall.Change] {
        var changes: [ToolCall.Change] = []
        var old: [String] = [], new: [String] = [], changed = false
        func close() {
            if changed { changes.append(.init(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))) }
            old = []; new = []; changed = false
        }
        for line in diff.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces) == "..." { close(); continue }
            let body = String(line.dropFirst())
            switch line.first {
            case "+": new.append(body); changed = true
            case "-": old.append(body); changed = true
            case " ": old.append(body); new.append(body)
            case nil: old.append(""); new.append("")
            default: old.append(line); new.append(line)
            }
        }
        close()
        return changes
    }

    /// A `workspace_git` call in words, "Git diff README.md", and as the git line it runs.
    static func git(_ args: [String: Any]) -> (summary: String, line: String) {
        func string(_ key: String) -> String? { (args[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let action = string("action") ?? "status"
        let paths = (args["paths"] as? [String] ?? []) + (string("path").map { [$0] } ?? [])
        let names = paths.map { ($0 as NSString).lastPathComponent }
        let all = args["all"] as? Bool == true
        let ref = string("ref")
        func target(_ fallback: String? = nil) -> String {
            let named = names.isEmpty ? (ref ?? fallback) : names.joined(separator: ", ")
            return named.map { " " + $0 } ?? ""
        }
        let quoted = paths.map(shellQuoted).joined(separator: " ")
        let summary: String
        var line = ["git"]
        switch action {
        case "diff":
            let staged = args["staged"] as? Bool == true
            summary = "Git diff" + target() + (staged ? " (staged)" : "")
            line += ["diff"] + (staged ? ["--cached"] : []) + [ref, quoted].compactMap { $0 }
        case "log":
            let find = string("grep") ?? string("search")
            summary = "Git log" + target() + (find.map { " for \"\($0)\"" } ?? "")
            line += ["log"] + (string("grep").map { ["--grep", shellQuoted($0)] } ?? [])
                + (string("search").map { ["-S", shellQuoted($0)] } ?? []) + [ref, quoted].compactMap { $0 }
        case "show": summary = "Git show" + target("HEAD"); line += ["show", ref ?? "HEAD"]
        case "blame": summary = "Git blame" + target(); line += ["blame", quoted]
        case "branch": summary = "Git branches"; line += ["branch"] + (all ? ["--all"] : [])
        case "stash_list": summary = "Git stash list"; line += ["stash", "list"]
        case "stage", "unstage":
            summary = "Git \(action)" + (all ? " all changes" : target())
            line += action == "stage" ? ["add"] + [all ? "--all" : quoted] : ["restore", "--staged"] + [all ? "." : quoted]
        case "commit":
            let message = string("message")?.split(separator: "\n").first.map(String.init)
            summary = "Git commit" + (message.map { ": \($0)" } ?? "")
            line += ["commit"] + (message.map { ["-m", shellQuoted($0)] } ?? []) + (quoted.isEmpty ? [] : ["--", quoted])
        case "checkout":
            let branch = string("branch") ?? ref ?? ""
            let create = args["create"] as? Bool == true
            summary = create ? "Git new branch \(branch)" : "Git checkout \(branch)"
            line += ["switch"] + (create ? ["-c"] : []) + [shellQuoted(branch)]
        case "discard": summary = "Git discard" + target(); line += ["restore", quoted]
        case "stash":
            let pop = string("stash_action") == "pop"
            summary = pop ? "Git stash pop" : "Git stash"; line += ["stash"] + (pop ? ["pop"] : [])
        default: summary = "Git \(action.replacingOccurrences(of: "_", with: " "))"; line += [action]
        }
        return (summary, line.filter { !$0.isEmpty }.joined(separator: " "))
    }

    static func call(_ d: [String: Any]) -> ToolCall {
        let name = d["tool"] as? String ?? "tool"
        let args = d["arguments"] as? [String: Any] ?? [:]
        let id = d["callId"] as? String ?? UUID().uuidString
        let path = args["path"] as? String
        let file = path.map { ($0 as NSString).lastPathComponent } ?? ""
        func string(_ key: String) -> String { args[key] as? String ?? "" }
        func cut(_ s: String) -> String { String(s.prefix(12_000)) }
        switch name {
        case "workspace_read_file":
            return ToolCall(id: id, name: name, category: .read, summary: "Read \(file)", detail: path ?? "")
        case "workspace_list_files":
            let folder = path.map { ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "."
            return ToolCall(id: id, name: name, category: .read, summary: "List \(folder)", detail: path ?? "")
        case "workspace_search_files":
            let what = args["symbols"] as? Bool == true ? "Find symbols for" : "Search for"
            return ToolCall(id: id, name: name, category: .search, summary: "\(what) \(string("query"))", detail: path ?? "")
        case "workspace_git":
            let git = git(args)
            return ToolCall(id: id, name: name, category: .command, summary: git.summary, detail: git.line)
        case "workspace_edit_file":
            let edits = (args["edits"] as? [[String: Any]] ?? [args]).compactMap { e -> ToolCall.Change? in
                (e["new_text"] as? String).map { .init(old: "", new: cut($0)) }
            }
            return ToolCall(id: id, name: name, category: .edit, summary: "Edit \(file)", detail: path ?? "", edits: edits)
        case "workspace_write_file":
            let verb = args["append"] as? Bool == true ? "Append to" : "Write"
            return ToolCall(id: id, name: name, category: .edit, summary: "\(verb) \(file)", detail: path ?? "",
                            edits: [.init(old: "", new: cut(string("content")))])
        case "web_fetch":
            let page = string("url").replacing(/^https?:\/\/(?:www\.)?/, with: "")
            return ToolCall(id: id, name: name, category: .web, summary: "Fetch \(page)", detail: string("url"))
        case "web_search":
            return ToolCall(id: id, name: name, category: .web, summary: "Search the web for \(string("query"))", detail: string("query"))
        default:
            // A specialist, such as `desertant_redact`, by its model's name.
            let model = name.hasPrefix("desertant_") ? String(name.dropFirst("desertant_".count)).capitalized : name
            let detail = (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return ToolCall(id: id, name: name, category: .other, summary: model, detail: args.isEmpty ? "" : String(detail.prefix(4000)))
        }
    }
}

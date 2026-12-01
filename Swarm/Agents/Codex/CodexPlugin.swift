import Foundation

/// OpenAI's Codex CLI. Codex keeps no registry, so runs are found by process and the
/// conversation is the newest rollout begun in its folder.
struct CodexPlugin: AgentPlugin {
    let kind = AgentKind("codex")
    let name = "Codex"
    let shortName = "Codex"
    let command = "codex"
    let mark = AgentMark.symbol("chevron.left.forwardslash.chevron.right")
    var transcripts: (any TranscriptSource)? { CodexTranscripts() }

    func matches(process: String) -> Bool { process.lowercased().hasPrefix("codex") }

    /// Each codex process in a pane, with the newest rollout begun in its folder.
    var scanScript: String? {
        #"""
        for pid in $(pgrep -x codex 2>/dev/null); do
          tm=$(pane_of "$pid"); [ -n "$tm" ] || continue
          cwd=$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1)
          f=$(\#(CodexTranscripts.findScript))
          id=""; last=""
          if [ -n "$f" ]; then
            id=$(head -c 4000 "$f" | grep -oE '"id":"[^"]+"' | head -n 1 | cut -d'"' -f4)
            last=$(tail -n 1 "$f" | grep -oE '"timestamp":"[^"]+"' | head -n 1 | cut -d'"' -f4)
          fi
          printf '@A~|~codex~|~%s~|~%s~|~~|~%s~|~%s~|~~|~~|~%s\n' "$pid" "$(ps -o ppid= -p "$pid" | tr -d ' ')" "$id" "$tm" "$last"
        done
        """#
    }

    /// Menus mark the current choice with ›, or > on the sign-in screen.
    func read(screen lines: [String]) -> AgentScreen {
        var screen = AgentScreen(headline: ScreenText.lastProse(lines))
        screen.working = lines.contains { $0.lowercased().contains("esc to interrupt") }
        screen.prompt = ScreenText.menu(in: lines, cursors: "›>")
        screen.signIn = ScreenText.signIn(in: lines, marker: "Enter this one-time code", message: "Sign in to Codex")
            ?? ScreenText.signIn(in: lines, marker: "Finish signing in via your browser", message: "Sign in to Codex")
            ?? expiredLogin(lines)
        return screen
    }

    /// Codex's menus move with the arrow keys and take Enter; numbers don't pick.
    func keys(choosing option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String] {
        prompt.arrowKeys(to: option)
    }

    /// An expired token reported on Codex's ■ error line. /logout quits Codex, which
    /// asks to sign in when started again.
    private func expiredLogin(_ lines: [String]) -> AgentSignIn? {
        guard let line = lines.suffix(15).last(where: { l in
            l.trimmingCharacters(in: .whitespaces).hasPrefix("■") && l.lowercased().contains("sign in again")
        }) else { return nil }
        let message = line.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "■ ")))
        return AgentSignIn(message: message, command: "/logout")
    }
}

struct CodexTranscripts: TranscriptSource {
    /// The newest rollout whose first record (session_meta) names the folder in $cwd.
    static let findScript =
        #"for f in $(ls -t "$HOME"/.codex/sessions/*/*/*/rollout-*.jsonl 2>/dev/null | head -n 60); do head -c 4000 "$f" | grep -qF "\"cwd\":\"$cwd\"" && { echo "$f"; break; }; done"#

    func locateScript(session: TmuxSession) -> String {
        """
        cwd=\(shellQuoted(session.path))
        f=$(\(Self.findScript))
        [ -n "$f" ] || exit 0
        head -c 4000 "$f" | grep -oE '"id":"[^"]+"' | head -n 1 | cut -d'"' -f4
        echo
        echo "$f"
        """
    }

    @MainActor func makeParser() -> any TranscriptParser { CodexTranscriptParser() }
}

/// Parses Codex's rollout, where `response_item` records carry the conversation.
/// Items without an id get a UUID, since a counter would repeat across parsers.
@MainActor
final class CodexTranscriptParser: TranscriptParser {
    func ingest(_ line: Data, into c: TranscriptBuilder) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if d["type"] as? String == "session_meta" || d["type"] as? String == "turn_context", let p = d["payload"] as? [String: Any] {
            if let cwd = p["cwd"] as? String { c.workingDirectory(cwd) }
            if d["type"] as? String == "turn_context" {
                let approval = p["approval_policy"] as? String
                let sandbox = (p["sandbox_policy"] as? [String: Any])?["type"] as? String
                let permissions = [approval.map { "Approvals: \($0)" }, sandbox.map { "Sandbox: \($0)" }].compactMap { $0 }.joined(separator: " · ")
                c.settings(model: p["model"] as? String, effort: (p["effort"] as? String)?.capitalized,
                           permissions: permissions.isEmpty ? nil : permissions)
            }
            return
        }
        guard d["type"] as? String == "response_item",
              let p = d["payload"] as? [String: Any], let type = p["type"] as? String else { return }
        let id = p["id"] as? String ?? UUID().uuidString
        switch type {
        case "message":
            let parts = p["content"] as? [[String: Any]] ?? []
            let text = parts.compactMap { $0["text"] as? String }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let images = parts.compactMap(Self.image)
            guard !text.isEmpty || !images.isEmpty else { return }
            switch p["role"] as? String {
            case "user":
                guard !text.hasPrefix("<"), !text.hasPrefix("# AGENTS.md") else { return }
                c.user(text, images: images, id: id)
            case "assistant":
                c.assistant(text, id: id)
            default:
                break
            }
        case "custom_tool_call", "function_call":
            let name = p["name"] as? String ?? "tool"
            let input = p["input"] as? String ?? p["arguments"] as? String ?? ""
            let callID = p["call_id"] as? String ?? id
            c.tool(Self.call(name: name, input: input, id: callID), id: id)
        case "custom_tool_call_output", "function_call_output":
            guard let callID = p["call_id"] as? String else { return }
            let output: String
            if let parts = p["output"] as? [[String: Any]] {
                output = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                c.toolResult(of: callID, text: output, isError: false)
                c.toolImages(of: callID, parts.compactMap(Self.image))
            } else {
                output = p["output"] as? String ?? ""
                c.toolResult(of: callID, text: output, isError: false)
            }
        default:
            break
        }
    }

    /// An `input_image` part's bytes, from its data URL.
    private static func image(_ part: [String: Any]) -> Data? {
        guard part["type"] as? String == "input_image", let url = part["image_url"] as? String,
              let comma = url.firstIndex(of: ","), url.hasPrefix("data:") else { return nil }
        return Data(base64Encoded: String(url[url.index(after: comma)...]))
    }

    /// Codex runs commands through `exec` (or calls other tools from an `exec` script)
    /// and edits files with `apply_patch`.
    private static func call(name: String, input: String, id: String) -> ToolCall {
        switch name {
        case "exec" where input.firstMatch(of: #/cmd:\s*"/#) == nil:
            let tool = input.firstMatch(of: #/tools\.(\w+)/#).map { String($0.output.1) } ?? "script"
            if tool.hasPrefix("web") {
                return ToolCall(id: id, name: tool, category: .web, summary: "Search the web", detail: String(input.prefix(4000)))
            }
            return ToolCall(id: id, name: tool, category: ToolCall.asksYou(tool) ? .question : .other, summary: tool, detail: String(input.prefix(4000)))
        case "exec", "shell", "exec_command":
            let cmd = input.firstMatch(of: #/cmd:\s*"((?:[^"\\]|\\.)*)"/#).map { String($0.output.1) }
                ?? (try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
                    .flatMap { ($0["command"] as? [String])?.joined(separator: " ") ?? $0["cmd"] as? String }
                ?? input
            let first = cmd.split(separator: "\n").first.map(String.init) ?? cmd
            return ToolCall(id: id, name: name, category: .command, summary: first, detail: String(cmd.prefix(4000)))
        case "apply_patch":
            let files = input.matches(of: #/\*\*\* (?:Update|Add|Delete) File: (.+)/#).map { ($0.output.1 as NSString).lastPathComponent }
            return ToolCall(id: id, name: name, category: .edit,
                            summary: files.isEmpty ? "Edit files" : "Edit \(files.joined(separator: ", "))",
                            detail: String(input.prefix(4000)))
        default:
            return ToolCall(id: id, name: name, category: ToolCall.asksYou(name) ? .question : .other, summary: name, detail: String(input.prefix(4000)))
        }
    }
}

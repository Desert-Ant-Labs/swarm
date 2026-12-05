import Foundation

/// Claude Code: spotted by its process title, matched to its pane through its registry
/// (~/.claude/sessions/<pid>.json), read from ~/.claude/projects/…/<session>.jsonl.
struct ClaudePlugin: AgentPlugin {
    let kind = AgentKind("claude")
    let name = "Claude Code"
    let shortName = "Claude"
    let command = "claude"
    let mark = AgentMark.drawn { ClaudeMark.image(size: $0) }
    var transcripts: (any TranscriptSource)? { ClaudeTranscripts() }

    /// Claude Code sets its process title to its version, e.g. 2.1.332.
    func matches(process: String) -> Bool {
        let c = process.lowercased()
        return c == "claude" || c.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil
    }

    /// Reads Claude Code's registry, counting only live pids since files outlive their
    /// agents. Title, last message and Claude's last reply come from the transcript's tail.
    var scanScript: String? {
        #"""
        v() { printf '%s' "$j" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p" | head -n 1; }
        for f in "$HOME"/.claude/sessions/*.json; do
          [ -f "$f" ] || continue
          j=$(head -c 8000 "$f")
          pid=$(printf '%s' "$j" | sed -n 's/.*"pid":\([0-9][0-9]*\).*/\1/p' | head -n 1)
          [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || continue
          tm=$(v tmux)
          [ -n "$tm" ] || continue
          sid=$(v sessionId)
          ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
          title=""; last=""; reply=""
          for tf in "$HOME"/.claude/projects/*/"$sid".jsonl; do
            if [ -f "$tf" ]; then
              recent=$(tail -c 300000 "$tf")
              title=$(printf '%s' "$recent" | grep -oE '"aiTitle":"([^"\\]|\\.)*"' | tail -n 1 | sed 's/^"aiTitle"://' | base64 | tr -d '\n')
              # The last message either way: a user or assistant line's timestamp.
              last=$(printf '%s' "$recent" | grep -E '"type":"(user|assistant)"' | tail -n 1 | grep -oE '"timestamp":"[^"]+"' | tail -n 1 | cut -d'"' -f4)
              # The start of Claude's last reply, still JSON-escaped, cut between characters.
              reply=$(printf '%s' "$recent" | grep -E '"type":"assistant"' | grep -oE '"type":"text","text":"([^"\\]|\\.){0,250}' | tail -n 1 | sed 's/^"type":"text","text"://' | base64 | tr -d '\n')
            fi
            break
          done
          printf '@A~|~claude~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s\n' "$pid" "$ppid" "$(v status)" "$sid" "$tm" "$(v name)" "$title" "$last" "$reply"
        done
        """#
    }

    /// Working while "esc to interrupt" shows. The headline is the first prose line of
    /// the last ⏺ message; tool calls and status notes also start with ⏺ and are skipped.
    func read(screen lines: [String]) -> AgentScreen {
        let cleaned = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        var screen = AgentScreen()
        screen.working = cleaned.contains { $0.contains("esc to interrupt") }
        screen.prompt = ClaudeScreen.prompt(in: lines)
        screen.signIn = ClaudeScreen.signIn(in: lines)
        screen.activeAgents = ClaudeScreen.activeAgents(in: cleaned)
        screen.backgroundCount = ClaudeScreen.backgroundCount(in: cleaned)
        screen.footer = ClaudeScreen.footer(in: cleaned, backgroundCount: screen.backgroundCount)
        screen.mode = ClaudeScreen.mode(in: cleaned)

        func isMessage(_ line: String) -> Bool {
            guard line.hasPrefix("⏺ ") else { return false }
            let body = line.dropFirst(2)
            if body.range(of: #"^[A-Z][A-Za-z]*(\(|$)"#, options: .regularExpression) != nil { return false }
            let lower = body.lowercased()
            let notes = ["background", "running ", "ran ", "remote control", "automatic replies",
                         "interrupted", "compact", "task ", "agent "]
            return !notes.contains(where: lower.hasPrefix) && !lower.contains("background command")
        }
        if let start = cleaned.lastIndex(where: isMessage) {
            let first = String(cleaned[start].dropFirst(2))
            screen.headline = ScreenText.isProse(first) ? first
                : cleaned[(start + 1)...].prefix { !$0.hasPrefix("⏺") && !$0.hasPrefix("❯") }.first(where: ScreenText.isProse)
        }
        let spinners: Set<Character> = ["✻", "✶", "✢", "✳", "✽", "·", "*"]
        if let s = cleaned.last(where: { line in
            guard let first = line.first, spinners.contains(first) else { return false }
            return line.contains("…") || line.contains(" for ") || line.contains("esc to interrupt")
        }) {
            screen.status = String(s.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "(esc to interrupt)", with: "")
                .replacingOccurrences(of: " · esc to interrupt", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        return screen
    }

    func suggestion(styled lines: [String]) -> String? { ClaudeScreen.suggestion(in: lines) }

    /// The resume hint Claude Code prints as it quits.
    let boilerplate = ["claude --resume"]

    /// What's above the input box, since the status lines under it change on their own.
    func content(of lines: [String]) -> [String] {
        guard let box = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("❯") }), box > 0 else {
            return lines
        }
        var above = Array(lines[..<box])
        while let last = above.last, last.trimmingCharacters(in: .whitespaces).allSatisfy({ "─━═-".contains($0) }) {
            above.removeLast()
        }
        return above
    }

    /// The screen decides working, since the registry stays "busy" while background
    /// shells run after a turn. The registry status still decides when the session needs you.
    func state(status: String?, screen: AgentScreen) -> AgentState {
        if screen.prompt != nil || screen.signIn != nil { return .needsYou }
        let s = status?.lowercased() ?? ""
        if ["wait", "permission", "input", "blocked", "attention", "ask"].contains(where: s.contains) { return .needsYou }
        return screen.working ? .working : .idle
    }
}

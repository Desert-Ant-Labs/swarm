import Foundation

/// One host's scan: the script that lists its tmux sessions, panes and live agent runs
/// in one go, and the parser that reads its output back into sessions.
enum HostScan {
    /// The scan script, run through `ConnectionPool.runScript`. It prints session lines,
    /// `@P` pane lines and `@A` agent-run lines, fields split by `~|~`.
    /// The separator is printable because tmux escapes control characters when a
    /// non-interactive ssh session has no UTF-8 locale. It ends in `true` so a missing
    /// state log doesn't give the scan a nonzero exit status, which would fail it. Its stderr
    /// goes nowhere, since any of it fails the whole scan: one grep the host's version refused
    /// once emptied every machine's sessions.
    static func script(sockets: [String], log: StateLog.Cursor? = nil) -> String {
        let script = #"""
        exec 2>/dev/null
        PATH=/opt/homebrew/bin:/usr/local/bin:$PATH
        L=$(locale -a 2>/dev/null | grep -iE '^(en_US|C)\.utf-?8$' | head -n 1)
        [ -n "$L" ] && export LC_ALL="$L" LANG="$L"
        S='~|~'
        t() { perl -e 'alarm shift; exec @ARGV' 10 tmux "$@"; }
        tmp=$(mktemp -d "${TMPDIR:-/tmp}/swarm-scan.XXXXXX")
        trap 'rm -rf "$tmp"' EXIT
        PS=$(ps -axo pid=,ppid=,comm= 2>/dev/null)
        busy_of() {
          printf '%s\n' "$PS" | awk -v p="$1" '$2 == p { n = $3; sub(/.*\//, "", n); sub(/^-/, "", n); if (n !~ /^(zsh|bash|sh|fish|gitstatusd.*)$/ && n != "") b = 1 } END { print b + 0 }'
        }
        k=0
        for sock in "" \#(sockets.map(shellQuoted).joined(separator: " ")); do
          k=$((k + 1))
          if [ -n "$sock" ]; then T="t -u -L $sock"; else T="t -u"; fi
          $T list-sessions -F "#{session_name}${S}#{session_windows}${S}#{session_attached}${S}#{window_activity}${S}#{session_created}${S}#{pane_current_command}${S}#{pane_current_path}${S}#{pane_pid}" 2>/dev/null > "$tmp/list-$k"
          i=0
          while IFS= read -r line; do
            i=$((i + 1))
            (
              name=${line%%"$S"*}
              pid=${line##*"$S"}
              rest=${line%"$S"*}
              tail=$($T capture-pane -p -J -t "=$name:" 2>/dev/null | sed 's/[[:space:]]*$//' | cat -s | tail -n 50 | base64 | tr -d '\n')
              dir=${rest##*"$S"}
              branch=$(git -C "$dir" symbolic-ref --short -q HEAD 2>/dev/null)
              printf '%s%s%s%s%s%s%s%s%s\n' "$sock" "$S" "$rest" "$S" "$(busy_of "$pid")" "$S" "$tail" "$S" "$branch" > "$tmp/session-$k-$i"
            ) &
          done < "$tmp/list-$k"
          $T list-panes -a -F "@P${S}${sock}${S}#{pane_id}${S}#{session_name}${S}#{pane_pid}${S}#{window_active}#{pane_active}" 2>/dev/null
          PANES="$PANES
        $($T list-panes -a -F "#{pane_pid} #{session_name}:#{window_id}.#{pane_id}" 2>/dev/null)"
        done
        wait
        cat "$tmp"/session-* 2>/dev/null
        # For agents found by their process: the tmux pane a pid runs in (session:@w.%p),
        # walking up its parents to the pane's shell.
        pane_of() {
          p=$1
          while [ -n "$p" ] && [ "$p" -gt 1 ]; do
            m=$(printf '%s\n' "$PANES" | awk -v p="$p" '$1 == p { sub(/^[0-9]+ /, ""); print; exit }')
            [ -n "$m" ] && { echo "$m"; return; }
            p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
          done
        }
        # Each agent's live runs, from its own registry.
        \#(Agents.all.compactMap(\.scanScript).joined(separator: "\n"))
        # What your devices have read and hidden here (see SharedState).
        # Once a day: images you sent and usage reports, after 30 days.
        c="$HOME/.cache/swarm"
        if [ -d "$c" ] && [ -z "$(find "$c/.cleaned" -mtime -1 2>/dev/null)" ]; then
          touch "$c/.cleaned"
          find "$c" -maxdepth 1 -name 'image-*' -mtime +30 -delete 2>/dev/null
          find "$c/usage" -name '*.json' ! -name limits.json -mtime +30 -delete 2>/dev/null
          find "$c/scan" -type f -mtime +7 -delete 2>/dev/null
        fi
        \#(stateLogScript(after: log))
        true
        """#
        return script
    }

    /// Prints the state log from `cursor` on, or whole when the file was replaced (folded) or
    /// shrank, after an `@L~|~inode~|~end~|~from` line. It stops at the last full line, so a
    /// line being written isn't read half, and reads only to `end`, which the next scan starts from.
    static func stateLogScript(after cursor: StateLog.Cursor?) -> String {
        #"""
        f="$HOME/.cache/swarm/state.log"
        if [ -f "$f" ]; then
          ino=$(ls -di "$f" | awk '{ print $1 }')
          end=$(wc -c < "$f" | tr -d ' ')
          if [ "$end" -gt 0 ] && [ "$(tail -c 1 "$f" | od -An -c | tr -d ' ')" != '\n' ]; then
            end=$((end - $(tail -n 1 "$f" | wc -c | tr -d ' ')))
          fi
          from=\#(cursor?.end ?? 0)
          [ "$ino" = \#(shellQuoted(cursor?.inode ?? "")) ] && [ "$from" -le "$end" ] || from=0
          echo "@L~|~$ino~|~$end~|~$from"
          head -c "$end" "$f" | tail -c +$((from + 1)) | sed 's/^/@S~|~/'
        fi
        """#
    }

    /// What one scan read: the host's sessions, and the state log lines it read.
    struct Snapshot: Sendable {
        var sessions: [TmuxSession]
        var log: StateLog.SharedState
    }

    /// The scan as a command. A read, so it may run again when the connection drops under it.
    /// Both parses, and the screen hashes, run off the main actor: the output holds every
    /// session's screen and, on a first scan, the host's whole state log.
    static func command(host: String, sockets: [String], log: StateLog.Cursor?) -> RemoteCommand<Snapshot> {
        RemoteCommand(.script(script(sockets: sockets, log: log)), timeout: timeout, retry: .idempotent) { out in
            Snapshot(sessions: parse(out, host: host), log: StateLog.parse(out, host: host))
        }
    }

    /// A scan reads every pane's screen and may wait on a busy tmux server, so it gets longer than most commands.
    static let timeout: Double = 40

    static func isoDate(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        return (try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(s, strategy: .iso8601))
    }

    /// Reads the scan's output into sessions, each joined to its live agent run.
    /// Pane ids repeat across tmux servers, so a run goes to the pane whose shell is its
    /// parent, then to one in the session its registry names; the active pane wins a tie.
    static func parse(_ out: String, host: String) -> [TmuxSession] {
        struct Pane { var socket: String?; var id: String; var session: String; var pid: Int; var active: Bool }
        var sessions: [TmuxSession] = []
        var panes: [Pane] = []
        var agents: [(run: AgentRun, ppid: Int, registrySession: String)] = []

        for line in out.split(separator: "\n") {
            let f = line.components(separatedBy: "~|~")
            switch f.first {
            case "@P":
                guard f.count >= 6 else { continue }
                panes.append(Pane(socket: f[1].isEmpty ? nil : f[1], id: f[2], session: f[3],
                                  pid: Int(f[4]) ?? 0, active: f[5] == "11"))
            case "@A":
                guard f.count >= 10, let pid = Int(f[2]) else { continue }
                let tmux = f[6]
                guard let dot = tmux.lastIndex(of: "."), tmux[tmux.index(after: dot)...].hasPrefix("%") else { continue }
                let pane = String(tmux[tmux.index(after: dot)...])
                let regSession = tmux.firstIndex(of: ":").map { String(tmux[..<$0]) } ?? ""
                agents.append((AgentRun(kind: AgentKind(f[1]), pid: pid, conversation: f[5], status: f[4], pane: pane,
                                        name: f[7].isEmpty ? nil : f[7], title: decodeTitle(f[8]),
                                        lastMessage: isoDate(f[9]),
                                        lastReply: f.count > 10 ? decodeReply(f[10]) : nil),
                               Int(f[3]) ?? 0, regSession))
            default:
                guard f.count >= 10, !f[1].isEmpty else { continue }
                let tailText = Data(base64Encoded: f[9]).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                sessions.append(TmuxSession(
                    host: host,
                    socket: f[0].isEmpty ? nil : f[0],
                    name: f[1],
                    windows: Int(f[2]) ?? 1,
                    attached: (Int(f[3]) ?? 0) > 0,
                    activity: Date(timeIntervalSince1970: Double(f[4]) ?? 0),
                    created: Date(timeIntervalSince1970: Double(f[5]) ?? 0),
                    command: f[6],
                    path: f[7],
                    tail: tailText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init),
                    busy: f[8] == "1",
                    branch: f.count > 10 && !f[10].isEmpty ? f[10] : nil
                ))
            }
        }

        var found: [String: (run: AgentRun, active: Bool)] = [:]
        for a in agents {
            let candidates = panes.filter { $0.id == a.run.pane }
            guard let p = candidates.first(where: { $0.pid == a.ppid || $0.pid == a.run.pid })
                    ?? candidates.first(where: { $0.session == a.registrySession })
                    ?? (candidates.count == 1 ? candidates[0] : nil) else { continue }
            let key = "\(p.socket ?? "")/\(p.session)"
            if let have = found[key], have.active || !p.active { continue }
            found[key] = (a.run, p.active)
        }
        for i in sessions.indices {
            sessions[i].run = found["\(sessions[i].socket ?? "")/\(sessions[i].name)"]?.run
            sessions[i].readScreen()
            sessions[i].screenDigest = screenHash(sessions[i])
        }
        return sessions
    }

    /// Decodes a base64 JSON string title into plain text.
    static func decodeTitle(_ b64: String) -> String? {
        guard let data = Data(base64Encoded: b64),
              let json = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let title = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed) as? String
        else { return nil }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    /// The first line of a reply sent as base64 of its JSON-escaped start, without Markdown's marks.
    static func decodeReply(_ b64: String) -> String? {
        guard let data = Data(base64Encoded: b64), let escaped = String(data: data, encoding: .utf8) else { return nil }
        // The cut can fall inside an escape, or between the halves of a character outside the
        // Basic Multilingual Plane, such as an emoji: drop what's left of it.
        let body = escaped.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(\\u[dD][89abAB][0-9a-fA-F]{2})?\\u[0-9a-fA-F]{0,3}$|\\u[dD][89abAB][0-9a-fA-F]{2}$"#,
                                  with: "", options: .regularExpression)
        // Its closing quote is cut off, unless the whole reply is there.
        func string(_ json: String) -> String? {
            try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed) as? String
        }
        guard let text = string(body) ?? string(body + "\""),
              let line = text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
        else { return nil }
        let plain = line
            .replacingOccurrences(of: #"^(#+|[-*]|\d+\.)\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
        return plain.isEmpty ? nil : plain
    }

    /// A hash of the screen content the agent's plugin selects, or of the whole tail.
    /// FNV-1a, so it matches across devices and launches, unlike Swift's `Hasher`.
    static func screenHash(_ s: TmuxSession) -> String {
        let lines = s.agent?.content(of: s.tail) ?? s.tail
        var h: UInt64 = 0xcbf29ce484222325
        for byte in lines.joined(separator: "\n").utf8 {
            h ^= UInt64(byte)
            h = h &* 0x100000001b3
        }
        return String(h, radix: 16)
    }
}

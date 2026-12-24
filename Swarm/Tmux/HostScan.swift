import Foundation

/// One host's scan: the shell that lists its tmux sessions, panes and live agent runs in one go,
/// run once (`command`) or in a loop on the host that prints a scan only when it changed
/// (`stream`), and the parser that reads its output back into sessions.
///
/// The output is lines of fields split by `~|~`: session lines, `@P` pane lines, `@A` agent-run
/// lines, and the state log's `@L` and `@S` lines. The separator is printable because tmux escapes
/// control characters when a non-interactive ssh session has no UTF-8 locale. The scripts send
/// stderr nowhere, since Citadel fails a command on any of it: one grep the host's version refused
/// once emptied every machine's sessions. They keep to what macOS, GNU and busybox share, and to
/// what BSD grep allows (no repetition over 255).
enum HostScan {
    /// Whether a scan reads the state log, and from where.
    enum LogRead: Sendable, Equatable {
        /// From the cursor on; whole without one.
        case from(StateLog.Cursor?)
        /// Not at all, while another reader (the stream) keeps the cursor.
        case skip
    }

    /// What one scan read: the host's sessions, and the state log lines it read if it read the log.
    struct Snapshot: Sendable {
        var sessions: [TmuxSession]
        var log: StateLog.SharedState?
        /// The `swarm` command or the host's name file is gone, so `HostProvisioner` installs again.
        var kitMissing: Bool
        /// What tells this start of the machine from the last: Linux's boot id, or the Mac's boot
        /// time. A new one means the machine restarted and its tmux sessions are gone.
        var boot: String?

        /// Both parses, and the screen hashes, run where this is called, off the main actor: the
        /// output holds every session's screen and, on a first scan, the host's whole state log.
        init(parsing out: String, host: String, readLog: Bool) {
            sessions = HostScan.parse(out, host: host)
            log = readLog ? StateLog.parse(out, host: host) : nil
            kitMissing = out.hasPrefix("@K~|~") || out.contains("\n@K~|~")
            boot = HostScan.boot(in: out)
        }
    }

    /// The `@B` line's boot, if the scan has one.
    static func boot(in out: String) -> String? {
        for line in out.split(separator: "\n") where line.hasPrefix("@B~|~") {
            let boot = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            return boot.isEmpty ? nil : boot
        }
        return nil
    }

    // MARK: - One scan

    /// The scan as a command. A read, so it may run again when the connection drops under it.
    /// `cleanup` lets the host's cache drop old files, at most once a day.
    static func command(host: String, sockets: [String], log: LogRead, cleanup: Bool = true) -> RemoteCommand<Snapshot> {
        let readLog = log != .skip
        return RemoteCommand(.script(script(sockets: sockets, log: log, cleanup: cleanup)), timeout: timeout, retry: .idempotent) { out in
            Snapshot(parsing: out, host: host, readLog: readLog)
        }
    }

    /// A scan reads every pane's screen and may wait on a busy tmux server, so it gets longer than most commands.
    static let timeout: Double = 40

    /// One scan's script. It ends in `true` so a missing state log doesn't give it a nonzero
    /// exit status, which would fail it.
    static func script(sockets: [String], log: LogRead = .from(nil), cleanup: Bool = true) -> String {
        var parts = [prelude(sockets: sockets), "now=0; LOOK=$(look)\nscan"]
        if cleanup { parts.append(cleanupScript) }
        if case .from(let cursor) = log { parts.append(startLog(at: cursor) + "\nread_log") }
        parts.append("true")
        return parts.joined(separator: "\n")
    }

    // MARK: - The stream

    /// How the host's loop paces itself, in seconds.
    enum Pace: String, Sendable {
        /// Between looks while someone can see the app. A look that finds nothing new costs a
        /// handful of processes.
        case watching = "1.5"
        /// While nobody can, or the device saves power: often enough for alerts.
        case resting = "6"

        /// A full scan at least this often, for what tmux's activity times don't show, such as an
        /// agent's status in its registry.
        static let fullScan = 15
        /// A line at least this often while nothing changes, so the app knows the stream is alive
        /// and the loop finds out, by a failed write, when the app is gone.
        static let heartbeat = 15
        /// The loop ends on its own after this long and the app starts another, so a loop whose
        /// client vanished without a failed write still goes away.
        static let lifetime = 1800
    }

    /// The scan as a loop on the host: a full scan when tmux shows any change (and for two
    /// seconds after, since its activity times count whole seconds), at least every
    /// `Pace.fullScan`, printed between `@F` and `@E` lines only when its output or the state log
    /// changed, with the lines the last frame had as their numbers there. Otherwise an `@H` line
    /// every `Pace.heartbeat`. SIGPIPE is ignored and every write is checked, so the loop exits
    /// the first time it can't reach the app.
    static func stream(sockets: [String], log: StateLog.Cursor?, pace: Pace = .watching, cleanup: Bool = true) -> RemoteStream {
        RemoteStream(script: streamScript(sockets: sockets, log: log, pace: pace, cleanup: cleanup), silence: silence)
    }

    /// How long the app waits for any line, heartbeats included, before it counts the stream dead:
    /// three missed beats.
    static let silence = Double(Pace.heartbeat * 3)

    static func streamScript(sockets: [String], log: StateLog.Cursor?, pace: Pace = .watching, cleanup: Bool = true) -> String {
        [prelude(sockets: sockets), "PACE=\(pace.rawValue)", cleanup ? cleanupScript : "", startLog(at: log), loopScript].joined(separator: "\n")
    }

    private static let loopScript = #"""
    trap '' PIPE
    trap 'exit 0' HUP INT TERM
    tok=$$
    started=$(date +%s); full=0; changed=0; said=$started; looked=""; logged=""; fresh=0
    : > "$tmp/out"; : > "$tmp/sent"; : > "$tmp/log"
    while :; do
      now=$(date +%s)
      [ $((now - started)) -ge \#(Pace.lifetime) ] && exit 0
      LOOK=$(look)
      [ "$LOOK" = "$looked" ] || { looked=$LOOK; changed=$now; }
      if [ $((now - changed)) -le 2 ] || [ $((now - full)) -ge \#(Pace.fullScan) ]; then
        if [ $((now - full)) -ge \#(Pace.fullScan) ]; then force_full=1; full=$now; else force_full=0; fi
        scan > "$tmp/out.new"
        if cmp -s "$tmp/out.new" "$tmp/out"; then :; else mv -f "$tmp/out.new" "$tmp/out"; fresh=1; fi
      fi
      # The log is read only when its file changed: the reading takes a dozen processes, this one.
      log=$(ls -li "$HOME/.local/state/swarm/state.log" "$HOME/.cache/swarm/state.log" 2>/dev/null)
      if [ "$log" != "$logged" ]; then
        logged=$log
        was="$lino:$lfrom"
        read_log > "$tmp/log"
        [ "$lino:$lfrom" = "$was" ] || fresh=1
      fi
      if [ "$fresh" = 1 ]; then
        # A line the last frame had goes as its number there: most of a frame is the screens of
        # sessions that didn't change.
        { echo "@F~|~$tok"
          awk -v S="$S" 'FILENAME == ARGV[1] { if (!($0 in at)) at[$0] = FNR; next } $0 in at { print "@=" S at[$0]; next } { print }' "$tmp/sent" "$tmp/out"
          cat "$tmp/log"; echo "@E~|~$tok"; } > "$tmp/frame"
        send "$tmp/frame"
        cp "$tmp/out" "$tmp/sent"
        # What the next frame says of the log unless it changes again.
        if [ -n "$lino" ]; then echo "@L~|~$lino~|~$lfrom~|~$lfrom"; fi > "$tmp/log"
        fresh=0; said=$now
      elif [ $((now - said)) -ge \#(Pace.heartbeat) ]; then
        echo "@H~|~$tok" > "$tmp/beat"
        send "$tmp/beat"
        said=$now
      fi
      sleep $PACE || sleep 2
    done
    """#

    // MARK: - Pieces

    /// Settings and functions both scripts share: `scan` prints one scan's sessions, panes and
    /// agent runs; `look` prints what tmux shows of them cheaply, to tell when to scan.
    private static func prelude(sockets: [String]) -> String {
        let socks = (["\"\""] + sockets.map(shellQuoted)).joined(separator: " ")
        return #"""
        exec 2>/dev/null
        PATH=/opt/homebrew/bin:/usr/local/bin:$PATH
        L=$(locale -a 2>/dev/null | grep -iE '^(en_US|C)\.utf-?8$' | head -n 1)
        [ -n "$L" ] && export LC_ALL="$L" LANG="$L"
        S='~|~'
        NL='
        '
        t() { perl -e 'alarm shift; exec @ARGV' 10 tmux "$@"; }
        tmp=$(mktemp -d "${TMPDIR:-/tmp}/swarm-scan.XXXXXX") || exit 1
        trap 'rm -rf "$tmp"' EXIT
        # A file to the app, within a minute: once the connection is gone but not closed, a write
        # waits forever, and loops piled up on the host for weeks.
        send() { perl -e 'alarm shift; exec @ARGV' 60 cat "$1" || exit 0; }
        # This start of the machine: Linux's boot id, else the Mac's boot time in seconds.
        BOOT=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || sysctl -n kern.boottime 2>/dev/null | sed -n 's/^{ sec = \([0-9]*\).*/\1/p')
        # busybox ps takes no -a, -x or -p and lists every process; macOS ps needs -ax for that.
        procs() { ps -axo "$1" 2>/dev/null || ps -o "$1" 2>/dev/null; }
        # A pid's parent from the scan's process list, else from ps for one started since.
        ppid_of() {
          case $TREE in
            *"$NL$1 "*) q=${TREE#*"$NL$1 "}; echo "${q%% *}" ;;
            *) ps -o ppid= -p "$1" 2>/dev/null | tr -d ' ' ;;
          esac
        }
        # A process's folder: /proc on Linux, where lsof is often missing; lsof on macOS.
        cwd_of() {
          readlink "/proc/$1/cwd" 2>/dev/null || lsof -a -p "$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1
        }
        # For agents found by their process: the tmux pane a pid runs in (session:@w.%p). TREE has
        # every process under a pane, so this starts no process.
        pane_of() {
          case $TREE in
            *"$NL$1 "*) q=${TREE#*"$NL$1 "}; q=${q#* }; printf '%s\n' "${q%%"$NL"*}" ;;
          esac
        }
        # Every session and pane on every server, in one tmux command each. It costs the loop
        # little when nothing changed, and a scan reads its sessions and panes from it.
        look() {
          for sock in \#(socks); do
            if [ -n "$sock" ]; then T="t -u -L $sock"; else T="t -u"; fi
            $T list-sessions -F "s${S}$sock${S}#{session_id}${S}#{session_name}${S}#{session_windows}${S}#{session_attached}${S}#{window_activity}${S}#{session_created}${S}#{pane_current_command}${S}#{pane_current_path}${S}#{pane_pid}" \; \
              list-panes -a -F "p${S}$sock${S}#{pane_id}${S}#{session_name}${S}#{pane_pid}${S}#{window_active}#{pane_active}${S}#{window_id}" 2>/dev/null
          done
        }
        # A session's line, with its screen and branch kept from the last scan while tmux says
        # nothing happened in it. A quiet session starts no process here.
        session() {
          rest=${1#*"$S"}; sock=${rest%%"$S"*}; rest=${rest#*"$S"}
          sid=${rest%%"$S"*}; rest=${rest#*"$S"}
          name=${rest%%"$S"*}; pid=${rest##*"$S"}; rest=${rest%"$S"*}; dir=${rest##*"$S"}
          act=${rest#*"$S"}; act=${act#*"$S"}; act=${act#*"$S"}; act=${act%%"$S"*}
          cf="$tmp/cache/$sock-${sid#?}"
          cact=""; cdir=""; tail=""; branch=""
          if [ "${force_full:-1}" != 1 ] && [ -f "$cf" ]; then
            { IFS= read -r cact; IFS= read -r cdir; IFS= read -r branch; IFS= read -r tail; } < "$cf"
          fi
          if [ -z "$tail" ] || [ "$cact" != "$act" ] || [ "$cdir" != "$dir" ]; then
            if [ -z "$tail" ] || [ "$cact" != "$act" ]; then
              if [ -n "$sock" ]; then T="t -u -L $sock"; else T="t -u"; fi
              # Trailing spaces off, where a no-break space isn't one: Claude's input box is `❯`
              # and one, which tells it from a message sent as a numbered list. Then one empty
              # line at most in a row, and the last 50.
              tail=$($T capture-pane -p -J -t "=$name:" 2>/dev/null | LC_ALL=C awk '{ sub(/[ \t\r\f\v]+$/, "") } $0 != "" || !b { l[n++] = $0 } { b = $0 == "" } END { for (i = n > 50 ? n - 50 : 0; i < n; i++) print l[i] }' | base64 | tr -d '\n')
            fi
            [ "$cdir" = "$dir" ] || branch=$(git -C "$dir" symbolic-ref --short -q HEAD 2>/dev/null)
            printf '%s\n%s\n%s\n%s\n' "$act" "$dir" "$branch" "$tail" > "$cf"
          fi
          case $BUSY in *" $pid "*) busy=1 ;; *) busy=0 ;; esac
          printf '%s\n' "$sock$S$rest$S$busy$S$tail$S$branch"
        }
        # What runs under each pane, for the lookups above and the agents' own.
        # TREE: `pid ppid session:@w.%p`. BUSY: the pids that run something other than a shell.
        # PS and ARGS: `pid ppid command`, by name and as the whole command line.
        processes() {
          PS=$(procs pid=,ppid=,comm=)
          TREE=$NL$({ printf '%s\n' "$LOOK"; echo "$S"; printf '%s\n' "$PS"; } | awk -v S="$S" '
            !ps && $0 == S { ps = 1; next }
            !ps { if (split($0, f, "~[|]~") >= 7 && f[1] == "p") pane[f[5]] = f[4] ":" f[7] "." f[3]; next }
            { up[$1] = $2; n = $3; sub(/.*\//, "", n); sub(/^-/, "", n)
              if (n != "" && n !~ /^(zsh|bash|sh|dash|ash|ksh|mksh|fish|gitstatusd.*)$/) busy[$2] = 1 }
            END {
              for (p in up) { q = p; for (i = 0; i < 64 && q > 1 && !(q in pane); i++) q = up[q]; if (q in pane) print p, up[p], pane[q] }
              printf "busy "; for (p in busy) printf "%s ", p; print ""
            }')$NL
          BUSY=${TREE##*"${NL}busy"}
          PS=$(printf '%s\n' "$PS" | under_panes)
          ARGS=$(procs pid=,ppid=,args= | under_panes)
        }
        under_panes() { { printf '%s\n' "$TREE"; echo "$S"; cat; } | awk -v S="$S" '!ps { if ($0 == S) ps = 1; else in_pane[$1] = 1; next } $1 in in_pane'; }
        # Prints the sessions and panes `look` found and each agent's live runs. Processes are what
        # a scan costs, so shell builtins do for everything that's looked up per
        # session or per process.
        scan() {
          mkdir -p "$tmp/cache"
          # Swarm's kit gone, such as after a cleanup of ~/.cache: the app puts it back.
          [ -x "$HOME/.cache/swarm/bin/swarm" ] && [ -e "$HOME/.local/state/swarm/host" ] || echo "@K~|~missing"
          [ -n "$BOOT" ] && echo "@B~|~$BOOT"
          # Reading them is most of a scan, and they matter when something starts or ends, which
          # tmux mostly shows: read again then, on a full scan, and after a few seconds anyway.
          shape=$(printf '%s\n' "$LOOK" | awk -F'~[|]~' '{ $7 = ""; print }')
          if [ "${force_full:-1}" = 1 ] || [ "$shape" != "$shaped" ] || [ $((now - processed)) -ge 5 ]; then
            shaped=$shape; processed=$now; processes
          fi
          while IFS= read -r line; do
            case $line in
              s"$S"*) session "$line" ;;
              p"$S"*) line=${line#p}; printf '%s\n' "@P${line%"$S"*}" ;;
            esac
          done <<EOF
        $LOOK
        EOF
          # Each agent's live runs, from its own registry.
        \#(Agents.all.compactMap(\.scanScript).joined(separator: "\n"))
          true
        }
        # The state log (see StateLog) from byte $lfrom of inode $lino on, or whole when the file
        # was replaced (folded) or shrank, after an @L~|~inode~|~end~|~from line. It stops at the
        # last full line, so a line being written isn't read half, and moves lino and lfrom to
        # where the next read starts. Nothing without a log.
        read_log() {
          f="$HOME/.local/state/swarm/state.log"
          [ -e "$f" ] || f="$HOME/.cache/swarm/state.log"
          [ -f "$f" ] || { lino=""; lfrom=0; return; }
          ino=$(ls -di "$f" | awk '{ print $1 }')
          end=$(wc -c < "$f" | tr -d ' ')
          if [ "$end" -gt 0 ] && [ "$(tail -c 1 "$f" | od -An -c | tr -d ' ')" != '\n' ]; then
            end=$((end - $(tail -n 1 "$f" | wc -c | tr -d ' ')))
          fi
          [ "$ino" = "$lino" ] && [ "$lfrom" -le "$end" ] || lfrom=0
          echo "@L~|~$ino~|~$end~|~$lfrom"
          head -c "$end" "$f" | tail -c +$((lfrom + 1)) | sed 's/^/@S~|~/'
          lino=$ino; lfrom=$end
        }
        """#
    }

    /// Where `read_log` starts: the cursor, or the whole file without one.
    private static func startLog(at cursor: StateLog.Cursor?) -> String {
        "lino=\(shellQuoted(cursor?.inode ?? "")); lfrom=\(cursor?.end ?? 0)"
    }

    /// Once a day: images and files you sent and usage reports after 30 days, scan caches after 7.
    private static let cleanupScript = #"""
    c="$HOME/.cache/swarm"
    if [ -d "$c" ] && [ -z "$(find "$c/.cleaned" -mtime -1 2>/dev/null)" ]; then
      touch "$c/.cleaned"
      find "$c" -maxdepth 1 -name 'image-*' -mtime +30 -delete 2>/dev/null
      find "$c/files" -mindepth 1 -maxdepth 1 -mtime +30 -exec rm -rf {} + 2>/dev/null
      find "$c/usage" -name '*.json' ! -name limits.json -mtime +30 -delete 2>/dev/null
      find "$c/scan" -type f -mtime +7 -delete 2>/dev/null
    fi
    """#

    static func isoDate(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        if s.contains(".") {
            return (try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
                ?? (try? Date(s, strategy: .iso8601))
        }
        return try? Date(s, strategy: .iso8601)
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
                                        lastReply: f.count > 10 && !f[10].isEmpty ? decodeReply(f[10]) : nil,
                                        home: f.count > 12 && !f[12].isEmpty ? f[12] : nil,
                                        homeTitle: f.count > 13 ? decodeTitle(f[13]) : nil),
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
        guard let text = string(body) ?? string(body + "\"") else { return nil }
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { l in
                !l.isEmpty
                    && !l.hasPrefix("```")
                    && !l.allSatisfy { "-_*─━=".contains($0) }
            }
        guard let line else { return nil }
        let plain = Self.cleanPreview(line)
        return plain.isEmpty ? nil : plain
    }

    /// Strips Markdown syntax (links including truncated tails, emphasis, headings, quotes, code ticks)
    /// so sidebar previews read as plain prose.
    static func cleanPreview(_ line: String) -> String {
        var s = line
        s = previewPrefix.replacing(in: s)
        s = previewLink.replacing(in: s, with: "$1")
        s = previewCutLink.replacing(in: s, with: "$1")
        s = previewCutBracket.replacing(in: s, with: "$1")
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
        s = previewSpaces.replacing(in: s, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let previewPrefix = NSRegularExpression.fixed(#"^(?:>+\s*|#+\s+|[-*•]\s+|\d+\.\s+)+"#)
    private static let previewLink = NSRegularExpression.fixed(#"!?\[([^\]]+)\]\([^)]+\)"#)
    private static let previewCutLink = NSRegularExpression.fixed(#"!?\[([^\]]+)\]\([^)]*$"#)
    private static let previewCutBracket = NSRegularExpression.fixed(#"!?\[([^\]]+)$"#)
    private static let previewSpaces = NSRegularExpression.fixed(#"\s{2,}"#)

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

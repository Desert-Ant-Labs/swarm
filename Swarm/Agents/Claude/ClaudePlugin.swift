import Foundation

/// Claude Code: spotted by its process title, matched to its pane through its registry
/// (~/.claude/sessions/<pid>.json), read from ~/.claude/projects/…/<session>.jsonl.
struct ClaudePlugin: AgentPlugin {
    let kind = AgentKind("claude")
    let name = "Claude Code"
    let shortName = "Claude"
    let command = "claude"
    func command(named name: String) -> String { "claude -n \(shellQuoted(name))" }
    func resumeCommand(conversation id: String) -> String? { "claude --resume \(shellQuoted(id))" }
    let mark = AgentMark.drawn { ClaudeMark.image(size: $0) }
    var transcripts: (any TranscriptSource)? { ClaudeTranscripts() }

    /// Claude Code sets its process title to its version, e.g. 2.1.332.
    func matches(process: String) -> Bool {
        let c = process.lowercased()
        return c == "claude" || c.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil
    }

    /// Reads Claude Code's registry, counting only live pids since files outlive their
    /// agents. Title, last message and Claude's last reply come from the transcript's tail,
    /// kept in ~/.cache/swarm/scan by the transcript's size, so an agent that wrote nothing
    /// since the last scan costs a `wc` instead of three passes over 300 KB.
    /// Registry files are named by pid, so a dead one costs a `kill -0` and nothing more.
    var scanScript: String? {
        #"""
        cs="$HOME/.cache/swarm/scan"
        [ -d "$cs" ] || (umask 077; mkdir -p "$cs")
        # Perl, which the scan already needs: one process for every run, where sed, grep and base64
        # took a dozen for each and grep read the transcript's end five times over.
        TREE="$TREE" CS="$cs" perl -e '
          my ($home, $cs, $S) = ($ENV{HOME}, $ENV{CS}, "~|~");
          my %tree = map { /^(\d+) (\d+) (.*)/ ? ($1 => [$2, $3]) : () } split /\n/, $ENV{TREE};
          sub names { opendir(my $d, $_[0]) or return; sort grep { !/^\./ } readdir $d }
          sub b64 {
            my $pad = (3 - length($_[0]) % 3) % 3;
            my $out = join "", map { substr($_, 1) } split /\n/, pack("u", $_[0]);
            $out =~ tr|` -_|AA-Za-z0-9+/|;
            substr($out, -$pad) = "=" x $pad if $pad;
            $out;
          }
          my @projects;
          for my $name (grep { /\.json$/ } names("$home/.claude/sessions")) {
            open(my $h, "<:raw", "$home/.claude/sessions/$name") or next;
            read($h, my $head, 8000); close $h;
            # The first line that has a field, its last match on that line.
            my ($pid, $tmux, $id, $status, $title0) = map { $head =~ /^.*$_/m ? $1 : "" }
              qr/"pid":(\d+)/, map { qr/"$_":"([^"\n]*)"/ } qw(tmux sessionId status name);
            my $run = $tree{$pid} or next;
            my ($ppid, $pane) = @$run;
            next unless $tmux ne "" && ($pane =~ /([^.]*)$/)[0] eq ($tmux =~ /([^.]*)$/)[0];
            my ($title, $last, $reply) = ("", "", "");
            @projects = names("$home/.claude/projects") unless @projects;
            my ($file) = grep { -f } map { "$home/.claude/projects/$_/$id.jsonl" } $id eq "" ? () : @projects;
            if (defined $file) {
              my $size = -s $file; my $cache = $id =~ /[^A-Za-z0-9-]/ ? "" : "$cs/claude-$id"; my $had = "";
              if ($cache ne "" && open(my $c, "<:raw", $cache)) { chomp(($had, $title, $last, $reply) = map { $_ // "" } (<$c>)[0 .. 3]); close $c; }
              if ($had ne $size && open(my $t, "<:raw", $file)) {
                seek($t, $size > 300000 ? $size - 300000 : 0, 0); read($t, my $recent, 300000); close $t;
                ($title, $last, $reply) = ("", "", "");
                my $string = qr/(?:[^"\\\n]|\\.)*/;
                for (my $i = length $recent; $title eq "" && ($i = rindex($recent, "\"aiTitle\":\"", $i - 1)) >= 0;) {
                  $title = b64("$1\n") if substr($recent, $i, 4000) =~ /^"aiTitle":("$string")/;
                  last if !$i;
                }
                for my $line (reverse split /\n/, $recent) {
                  if ($last eq "" && $line =~ /"type":"(?:user|assistant)"/) { $last = $1 if $line =~ /.*"timestamp":"([^"]+)"/; }
                  # The start of the last reply, still JSON-escaped, cut between characters.
                  if ($line =~ /"type":"assistant"/) {
                    my @text = $line =~ /"type":"text","text":("(?:[^"\\\x80-\xff]|[\xc0-\xff][\x80-\xbf]*|\\.){0,250})/g;
                    if (@text) { $reply = b64("$text[-1]\n"); last; }
                  }
                }
                # Written aside and moved, since another device can scan at the same time.
                umask 077;
                if ($cache ne "" && open(my $c, ">:raw", "$cache.$$")) { print $c "$size\n$title\n$last\n$reply\n"; close $c; rename "$cache.$$", $cache; }
              }
            }
            print join($S, "\@A", "claude", $pid, $ppid, $status, $id, $pane, $title0, $title, $last, $reply), "\n";
          }
        '
        # Claude Code before it's in the registry, such as at the folder trust check a new login
        # asks for first: so the session opens in the conversation, with the check as its prompt.
        # The process is "claude", or its version (2.1.337) where the name comes from the binary.
        printf '%s\n' "$PS" | awk '{ n = $3; sub(/.*\//, "", n) } n == "claude" || n ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ { print $1, $2 }' |
        while read -r pid ppid; do
          [ -e "$HOME/.claude/sessions/$pid.json" ] && continue
          tm=$(pane_of "$pid")
          [ -n "$tm" ] || continue
          printf '@A~|~claude~|~%s~|~%s~|~~|~~|~%s~|~~|~~|~~|~\n' "$pid" "$ppid" "$tm"
        done
        """#
    }

    /// Working while the spinner line counts up or "esc to interrupt" shows; the mode line
    /// shows the background count in its place. The headline is the first prose line of
    /// the last ⏺ message; tool calls and status notes also start with ⏺ and are skipped.
    func read(screen lines: [String]) -> AgentScreen {
        let cleaned = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        var screen = AgentScreen()
        let spinner = ClaudeScreen.spinner(in: cleaned)
        screen.working = spinner?.counting == true || cleaned.contains { $0.contains("esc to interrupt") }
        screen.prompt = ClaudeScreen.prompt(in: lines)
        screen.signIn = ClaudeScreen.signIn(in: lines)
        if !screen.working && screen.prompt == nil && screen.signIn == nil {
            screen.notice = ClaudeScreen.notice(in: content(of: lines))
        }
        screen.activeAgents = ClaudeScreen.activeAgents(in: cleaned)
        screen.backgroundCount = ClaudeScreen.backgroundCount(in: cleaned)
        screen.footer = ClaudeScreen.footer(in: cleaned, backgroundCount: screen.backgroundCount)
        screen.mode = ClaudeScreen.mode(in: cleaned)

        func isMessage(_ line: String) -> Bool {
            guard line.hasPrefix("⏺ ") else { return false }
            let body = line.dropFirst(2)
            if Self.toolLine.matches(String(body)) { return false }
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
        screen.status = spinner?.status
        return screen
    }

    /// A tool call's line, "Bash(…)" or a bare tool name, compiled once since every poll reads it.
    private static let toolLine = NSRegularExpression.fixed(#"^[A-Z][A-Za-z]*(\(|$)"#)

    func suggestion(styled lines: [String]) -> String? { ClaudeScreen.suggestion(in: lines) }

    /// Claude's terminal cuts each running subagent's line to the pane's width
    /// ("general-purpose  Read… 39s"), so those lines come from the transcript instead, with
    /// each subagent's whole description and how long it has run.
    func footer(_ lines: [String], runningAgents: [BackgroundTask], now: Date) -> [String] {
        let isAgentLine: (String) -> Bool = { $0.hasPrefix("◯ ") || $0.hasPrefix("○ ") || $0.hasPrefix("◉ ") }
        guard !runningAgents.isEmpty, let first = lines.firstIndex(where: isAgentLine) else { return lines }
        let agents = runningAgents.map { task -> String in
            let time = task.startedAt.map {
                Duration.seconds(now.timeIntervalSince($0))
                    .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
            }
            return "◯ " + task.title + (time.map { "  " + $0 } ?? "")
        }
        var shown = lines.filter { !isAgentLine($0) }
        shown.insert(contentsOf: agents, at: min(first, shown.count))
        return shown
    }

    /// The review's "Submit answers" row; the other row goes back to edit them.
    func submitChoice(inReview prompt: AgentPrompt) -> AgentPrompt.Option? {
        prompt.options.first { $0.label == "Submit answers" }
    }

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

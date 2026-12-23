import Foundation

/// Desert Ant language models on the machine, in the Desert Ant CLI's chat (`da chat`). New Session
/// sets the machine up, lists its models and starts `swarm-ant`, which opens the chat on the model
/// in the session's folder, named after the session. The chat writes its conversation as it goes
/// and asks before each edit with a `? ` line, answered by one key.
struct DesertAntPlugin: AgentPlugin {
    let kind = AgentKind("desert-ant")
    let name = "Desert Ant"
    let shortName = "Desert Ant"
    let command = "da"
    let rowLabel = "desert ant"
    let mark = AgentMark.drawn { DesertAntMark.image(size: $0) }
    let listedFirst = true
    /// Only `da chat` writes a conversation: the CLI's other commands, such as `da serve` typed in
    /// a shell, stay terminals.
    let conversationNeedsRun = true
    var transcripts: (any TranscriptSource)? { DesertAntTranscripts() }

    /// `swarm-ant`, which HostKit puts on every machine.
    private static let ant = "\"$HOME/.cache/swarm/bin/swarm-ant\""

    /// Installs the CLI, or updates one too old to write the conversation as it goes.
    var installCommand: String? { "\(Self.ant) --prepare" }
    /// The chat's status file names each phase, in ant words such as "Scouting" or "Sifting sand".
    var namesStepsInOneWord: Bool { true }
    /// The chat's file tools reach one folder, and `/dir` moves them; the rest of the line is the path.
    func workingFolderCommand(_ path: String) -> String? { "/dir \(path)" }
    /// The rest of the line is the path here too.
    func fileCommand(_ path: String) -> String? { "/file \(path)" }
    var hasChatSettings: Bool { true }
    /// The chat's slash commands for a change. Ask Each Time from Off turns web on, and then
    /// stops it going unasked, which `/web on` alone keeps when it was allowed for good.
    func commands(for change: ChatSettingChange, from current: ChatSettings) -> [String] {
        switch change {
        case .web(.off): ["/web off"]
        case .web(.always): ["/web always"]
        case .web(.ask):
            current.web == true ? ["/web ask"] : current.webAlways == true ? ["/web on", "/web ask"] : ["/web on"]
        case .autoEdit(.off): ["/auto-edit off"]
        case .autoEdit(.chat): ["/auto-edit on"]
        case .autoEdit(.project): ["/auto-edit save"]
        case .mode(.plan): ["/mode plan"]
        // Off clears auto-edit saved for the project too, which /mode ask leaves.
        case .mode(.ask): current.shownMode == .autoEdit ? ["/auto-edit off"] : ["/mode ask"]
        case .mode(.autoEdit): ["/mode auto-edit"]
        case .allow(let rule): ["/allow \(rule)"]
        case .disallow(let rule): ["/allow rm \(rule)"]
        case .clearAllowList: ["/allow clear"]
        case .protect(let path): ["/protect add \(path)"]
        case .unprotect(let path): ["/protect rm \(path)"]
        case .clearProtected: ["/protect clear"]
        case .context(let mode): ["/context \(mode)"]
        case .compact: ["/compact"]
        case .tools(let on): [on ? "/tools on" : "/tools off"]
        case .thinking(let on): [on ? "/think on" : "/think off"]
        case .replyLimit(let limit): ["/max-tokens \(limit.map(String.init) ?? "auto")"]
        case .temperature(let t): ["/temp \(String(format: "%.1f", t))"]
        }
    }

    func command(for action: TurnAction) -> String? {
        switch action {
        case .retry: "/retry"
        case .undo: "/undo"
        case .newChat: "/new"
        }
    }

    var modelStorage: ModelStorage? { DesertAntStorage.storage }

    var setup: AgentSetup? {
        // Each prints a line only when it has news, so a missing script reads as ready and the
        // model list says what's wrong.
        AgentSetup(
            status: RemoteCommand(.line("[ -x \(Self.ant) ] && \(Self.ant) --status; true"),
                                  timeout: 20, retry: .idempotent, parse: Self.line),
            run: RemoteCommand(.line("\(Self.ant) --prepare; true"), timeout: 900, retry: .unsent, parse: Self.line))
    }

    private static func line(_ out: String) -> String? {
        let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// `da` is a link to `desertant`, the name tmux sees.
    func matches(process: String) -> Bool { process == "desertant" || process == "da" }

    /// With no model picked, the CLI's own chat asks for one.
    func command(named name: String) -> String { "da chat" }
    /// The chat again, on its model and folder, with its history.
    func resumeCommand(conversation id: String) -> String? { "\(Self.ant) --resume \(shellQuoted(id))" }

    func command(named name: String, model: String) -> String {
        "\(Self.ant) \(shellQuoted(model)) \(shellQuoted(name))"
    }

    /// Each `da chat` in a pane, with its conversation: the newest chat file naming its pid.
    var scanScript: String? {
        #"""
        for pid in $(procs pid=,ppid=,args= | awk '\#(DesertAntTranscripts.isChat) { print $1 }'); do
          tm=$(pane_of "$pid"); [ -n "$tm" ] || continue
          f=$(\#(DesertAntTranscripts.fileOfPid))
          id=""; last=""
          if [ -n "$f" ]; then
            id=$(basename "$f" .jsonl); id=${id##*_}
            last=$(tail -n 1 "$f" | grep -oE '"timestamp":"[^"]+"' | head -n 1 | cut -d'"' -f4)
          fi
          st=$(\#(DesertAntState.scanState(pid: "$pid")))
          printf '@A~|~desert-ant~|~%s~|~%s~|~%s~|~%s~|~%s~|~~|~~|~%s\n' "$pid" "$(ppid_of "$pid")" "$st" "$id" "$tm" "$last"
        done
        """#
    }

    /// The state file of the chat the pane runs: the one whose pid is the pane's process or
    /// one of its children, as a chat started from a shell is.
    func stateCommand(_ tmux: TmuxCommand) -> String? {
        // One line: it runs inside the stream's command as well as on its own.
        let find = [
            #"d="\#(DesertAntState.folder)"; [ -d "$d" ] || exit 0; pp=$(\#(tmux.panePID)); [ -n "$pp" ] || exit 0"#,
            #"for f in "$d"/*.json; do [ -f "$f" ] || continue; q=${f##*/}; q=${q%.json}; i=0"#,
            #"while [ "$i" -lt 4 ] && [ "$q" -gt 1 ] 2>/dev/null; do"#,
            #"if [ "$q" = "$pp" ]; then printf '\#(ScreenReader.stateMark)'; tr -d '\n' < "$f"; echo; exit 0; fi"#,
            #"q=$(ps -o ppid= -p "$q" 2>/dev/null | tr -d ' '); i=$((i + 1)); done; done"#,
        ].joined(separator: "; ").replacingOccurrences(of: "do; ", with: "do ")
        return "( \(find) )"
    }

    func read(screen lines: [String], state: String?) -> AgentScreen {
        let screen = read(screen: lines)
        guard let state = state.flatMap(DesertAntState.parse) else { return screen }
        return state.applied(to: screen)
    }

    /// The chat's state from its file when the scan read one, else from its screen.
    func state(status: String?, screen: AgentScreen) -> AgentState {
        switch status ?? "" {
        case "": break
        case "awaiting_approval": return .needsYou
        case "idle", "error": return screen.prompt != nil ? .needsYou : .idle
        default: return .working
        }
        if screen.prompt != nil || screen.signIn != nil || screen.waiting != nil { return .needsYou }
        return screen.working ? .working : .idle
    }

    func read(screen lines: [String]) -> AgentScreen {
        let output = Self.output(of: lines)
        var screen = AgentScreen(headline: output.map { $0.trimmingCharacters(in: .whitespaces) }
            .last { ScreenText.isProse($0) && !Self.isStats($0) })
        let last = lines.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?.trimmingCharacters(in: .whitespaces) ?? ""
        let working = lines.last { $0.hasPrefix("── ") && $0.contains("Working") }
        let loading = working == nil ? Self.status(ofLoading: last) : nil
        screen.working = working != nil || loading != nil
        screen.status = working.map(Self.status(ofWorking:)) ?? loading
        screen.prompt = Self.approval(in: lines)
        if let status = lines.suffix(3).last(where: { $0.contains(" ctx") }),
           let m = status.firstMatch(of: #/^\s*(.+?) \((Silver|Standard)\) · /#) {
            screen.model = String(m.output.1)
            screen.effort = String(m.output.2)
            var settings = screen.settings ?? ChatSettings()
            settings.web = Self.web(inStatusLine: status)
            screen.settings = settings
        }
        return screen
    }

    /// Whether the chat's status line says web is on: it lists "web" among its parts. At full
    /// width, with the shortcuts on its right, a line without it says web is off; a narrower
    /// line drops it first, and then says nothing.
    static func web(inStatusLine line: String) -> Bool? {
        let parts = line.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.contains("web") { return true }
        return line.contains("/help") ? false : nil
    }

    /// The working line as the live row reads a status: its tokens as they count, and a phase
    /// such as "compacting context" as the step, the way agy's "Reading file…" names one.
    static func status(ofWorking line: String) -> String {
        let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: "─ "))
        let parts = trimmed.components(separatedBy: " · ")
        func counts(_ p: String) -> Bool { p.wholeMatch(of: #/\d+(?:\.\d+)?[hms](?: \d+[ms])?/#) != nil || p.contains("tokens") }
        guard var phase = parts.dropFirst().first(where: { !counts($0) }) else { return trimmed }
        let rest = parts.dropFirst().filter { $0 != phase }
        // Before its first token the model reads: the prompt, then each round's step results.
        let writing = rest.contains { $0.contains("tokens") }
        if phase == "reading" { phase = "reading prompt" }
        if phase == "Synthesizing", !writing { phase = "reading results" }
        if phase == "loading the model" { phase = "loading model" }
        return ([phase.prefix(1).uppercased() + phase.dropFirst() + "…"] + rest).joined(separator: " ")
    }

    /// The line a chat shows while it starts, such as `✱  Loading Qwen4 35B-A3B  45%` or
    /// `✱  Downloading Gemma 4 E4B  1.2 GB of 5.2 GB`, as a status that names the step:
    /// "Loading Qwen4 35B-A3B… 45%". Its spinner goes, and the counts follow the ellipsis.
    static func status(ofLoading line: String) -> String? {
        guard let m = line.firstMatch(of: #/^[^\p{L}]*((?:Loading|Downloading) \S.*?)\s*$/#) else { return nil }
        let parts = String(m.output.1).components(separatedBy: "  ")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let head = parts.first else { return nil }
        return ([head + "…"] + parts.dropFirst()).joined(separator: " ")
    }

    /// What the chat printed, without the input box and status line under it.
    static func output(of lines: [String]) -> [String] {
        guard let box = lines.indices.suffix(6).last(where: {
            $0 > 0 && lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("❯ ")
                && lines[$0 - 1].trimmingCharacters(in: .whitespaces).allSatisfy { $0 == "─" }
        }) else { return lines }
        return Array(lines[..<(box - 1)])
    }

    /// A reply's speed line, such as `144.2 tok/s · 74 tok · 319ms ttft · 475MB`.
    private static func isStats(_ line: String) -> Bool { line.contains(" tok/s · ") }

    /// An approval waiting: a `? ` line, the diff under it, then its choices, such as
    /// `y yes  ·  a yes to notes.md for this session  ·  n no  ›`. Each takes its key alone; once
    /// answered, the key shows after the `›` and the approval is gone. A long diff can push the
    /// `? ` line off the screen: then the diff is what's above the choices, and the file comes
    /// from the choice that names it.
    static func approval(in lines: [String]) -> AgentPrompt? {
        guard let row = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              case let choices = lines[row].trimmingCharacters(in: .whitespaces), choices.hasSuffix("›") else { return nil }
        let options = choices.dropLast().components(separatedBy: "·").compactMap { part -> AgentPrompt.Option? in
            let words = part.trimmingCharacters(in: .whitespaces)
            guard let space = words.firstIndex(of: " ") else { return nil }
            let label = words[words.index(after: space)...].trimmingCharacters(in: .whitespaces)
            return AgentPrompt.Option(key: String(words[..<space]), label: label.prefix(1).uppercased() + label.dropFirst())
        }
        guard options.contains(where: { $0.key == "y" }), options.contains(where: { $0.key == "n" }) else { return nil }
        let ask = lines[..<row].lastIndex { $0.hasPrefix("? ") }
        let named = options.lazy.compactMap { $0.label.firstMatch(of: #/^Yes to (\S+) for this session$/#)?.output.1 }.first
        var question = ask.map { String(lines[$0].dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        var shown = ask.map { Array(lines[($0 + 1)..<row]) } ?? diffLines(above: row, in: lines)
        let file = question?.firstMatch(of: #/^\w+(?: to)? (\S+)/#).map { String($0.output.1) } ?? named.map(String.init)
        if question == nil { question = file.map { "Change \($0)" } ?? "Allow this?" }
        var prompt = AgentPrompt(question: question ?? "", options: options)
        prompt.isScopedApproval = AgentPrompt.isScoped(options.map(\.key))
        // The chat's warnings sit over the change: "  ! Protected path (manifest): ..."
        prompt.warnings = shown.compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("! ") ? String(t.dropFirst(2)) : nil
        }
        shown.removeAll { $0.trimmingCharacters(in: .whitespaces).hasPrefix("! ") }
        if let changes = diff(in: shown), let file {
            prompt.edit = .init(file: file, changes: changes)
        } else {
            prompt.context = shown.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return prompt
    }

    /// The diff lines just above `row`, up to the first line that isn't one.
    private static func diffLines(above row: Int, in lines: [String]) -> [String] {
        var start = row
        func wrapped(_ line: String) -> Bool { line.hasPrefix("     ") && line.trimmingCharacters(in: .whitespaces) != "..." }
        while start > 0, wrapped(lines[start - 1]) || lines[start - 1].trimmingCharacters(in: .whitespaces).isEmpty
                || diff(in: Array(lines[(start - 1)..<row])) != nil {
            start -= 1
        }
        // A wrapped line cut off at the top has no start to join.
        while start < row, wrapped(lines[start]) { start += 1 }
        return Array(lines[start..<row])
    }

    /// An approval's diff as the chat draws it, each line numbered with its mark (`   4 + text`,
    /// `   3 - text`, `   2   text`) and `...` where lines are left out. Nil when the lines
    /// aren't one. A long line wraps onto lines indented past the numbers, and joins back.
    static func diff(in lines: [String]) -> [ToolCall.Change]? {
        var unified: [String] = []
        for line in lines where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            if line.trimmingCharacters(in: .whitespaces) == "..." { unified.append("..."); continue }
            // The terminal drops trailing spaces: a blank added line reads "4 +", a blank one "2".
            if let m = line.firstMatch(of: #/^\s*\d+(?: ([+-])(?: (.*))?|   (.*))?$/#) {
                unified.append((m.output.1.map(String.init) ?? " ") + String(m.output.2 ?? m.output.3 ?? ""))
            } else if line.hasPrefix("     "), let last = unified.last, last != "..." {
                unified[unified.count - 1] = last + " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                return nil
            }
        }
        let changes = DesertAntTranscriptParser.changes(inDiff: unified.joined(separator: "\n"))
        return changes.isEmpty ? nil : changes
    }

    var launchModels: RemoteCommand<[AgentModel]>? {
        let script = """
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        command -v da >/dev/null 2>&1 || exit 0
        list=$(da models --group llm --json 2>/dev/null)
        printf '%s\\n' "$list"
        echo '\(Self.separator)'
        da doctor --json 2>/dev/null
        # Each model's card, for its download size, which the list leaves out.
        for id in $(printf '%s\\n' "$list" | sed -n 's/^    "id" *: *"\\([^"]*\\)".*/\\1/p'); do
          echo '\(Self.cardSeparator)'
          da info "$id" --json 2>/dev/null
        done
        """
        return RemoteCommand(.script(script), timeout: 20, retry: .idempotent, parse: Self.models)
    }

    private static let separator = "@@doctor"
    private static let cardSeparator = "@@info"

    /// The language models that run on the machine, from `da models --group llm --json` and the
    /// readiness in `da doctor --json` after the separator: those on disk first, then the CLI's
    /// recommendations in its order, then the rest. Each one's size, on disk or to download,
    /// comes from its `da info --json` card after the cards' separators.
    nonisolated static func models(in output: String) -> [AgentModel] {
        let cards = output.components(separatedBy: "\n\(cardSeparator)\n")
        var bytes: [String: Int64] = [:]
        for card in cards.dropFirst() {
            guard let c = json(card) as? [String: Any], let id = c["id"] as? String,
                  let n = c["approximateDownloadBytes"] as? NSNumber else { continue }
            bytes[id] = n.int64Value
        }
        let parts = cards[0].components(separatedBy: "\n\(separator)\n")
        guard let catalog = parts.first.flatMap({ json($0) as? [[String: Any]] }) else { return [] }
        let readiness = (parts.count > 1 ? json(parts[1]) as? [String: Any] : nil)?["llmReadiness"] as? [String: Any]
        let downloaded = readiness?["downloaded"] as? [String] ?? []
        let recommended = readiness?["recommended"] as? [String] ?? []
        // The list's runnableHere holds only for a model already on disk, so whether one runs
        // here comes from its memory fit and its backend instead.
        let models = catalog.compactMap { entry -> AgentModel? in
            guard let id = entry["id"] as? String else { return nil }
            let blocked = blocked(entry)
            guard blocked != nil || (entry["compatibility"] as? String)?.hasPrefix("supported") != false else { return nil }
            let local = entry["localPath"] is String || downloaded.contains(id)
            let size = ((entry["sizeBytes"] as? NSNumber)?.int64Value ?? bytes[id]).map {
                // "11.37GB": the unit against the number, as Desert Ant writes sizes.
                String(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file).filter { !$0.isWhitespace })
            }
            return AgentModel(id: id, name: entry["name"] as? String ?? id, detail: size, onMachine: local, blocked: blocked)
        }
        func rank(_ m: AgentModel) -> Int {
            let later = downloaded.count + recommended.count + 1
            if m.blocked != nil { return later + recommended.count + 1 }
            if m.onMachine { return downloaded.firstIndex(of: m.id) ?? downloaded.count }
            if let i = recommended.firstIndex(of: m.id) { return later + i }
            return later + recommended.count
        }
        return models.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// What the machine lacks for a model: memory, or the disk space the CLI asks for, as in
    /// "Qwen4 35B-A3B Silver needs 24.99GB free disk space (only 10.55GB available)".
    nonisolated private static func blocked(_ entry: [String: Any]) -> String? {
        if entry["ramFit"] as? String == "too large" { return "Needs more memory" }
        guard let words = entry["compatibility"] as? String,
              let m = words.firstMatch(of: #/needs (\S+) free disk space(?: \(only (\S+) available\))?/#) else { return nil }
        return "Needs \(m.output.1) of free space" + (m.output.2.map { ", has \($0)" } ?? "")
    }

    private static func json(_ text: String) -> Any? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))
    }
}

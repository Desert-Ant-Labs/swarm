import Foundation

/// A model downloading on a machine, or done or failed downloading.
struct ModelDownload: Equatable, Sendable {
    enum State: String, Sendable { case downloading, verifying, done, failed, cancelled }
    let model: String
    var state: State
    var completed: Int64?
    var total: Int64?
    var error: String?

    var fraction: Double? {
        guard let completed, let total, total > 0 else { return nil }
        return min(1, Double(completed) / Double(total))
    }
    var isRunning: Bool { state == .downloading || state == .verifying }
}

/// An agent that can list the models a machine fits and download them, as Desert Ant's sheet shows.
protocol ModelCatalog: Sendable {
    /// The models that fit the machine, those on it first; nil when it couldn't be asked.
    func catalog(on host: Host) async -> [AgentModel]?
    /// The downloads the machine runs or ran, by model id.
    func downloads(on host: Host) async -> [String: ModelDownload]?
    /// Starts downloading `id` in the background on the machine; false when it didn't start.
    func download(_ id: String, standard: Bool, on host: Host) async -> Bool
    func cancelDownload(_ id: String, on host: Host) async
    /// Deletes the model's files from the machine: nil when they're gone, else why not.
    func delete(_ id: String, on host: Host) async -> String?
}

/// `da pull` run in the background on the session's machine, so a download goes on with the app
/// closed, and any device follows it. da keeps each download's state in
/// `~/.cache/desert-ant/downloads/<id>-<edition>.json`, with its bytes; a pull Swarm started is
/// also known by its pid and exit code in `~/.cache/swarm/ant/pulls`, for a `da` that writes no
/// state yet.
enum DesertAntDownloads {
    private static let pulls = "\"$HOME/.cache/swarm/ant/pulls\""
    private static let path = #"export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH""#

    /// Model ids go into the scripts as they are, so only plain ones are taken.
    static func isPlain(_ id: String) -> Bool {
        !id.isEmpty && id.count < 100 && id.allSatisfy { $0.isLetter || $0.isNumber || "-._".contains($0) } && !id.hasPrefix("-")
    }

    static let status = RemoteCommand<[String: ModelDownload]>(.script("""
        for f in "$HOME"/.cache/desert-ant/downloads/*.json; do
          [ -f "$f" ] || continue
          pid=$(grep -o '"pid" *: *[0-9]*' "$f" | grep -o '[0-9]*$')
          alive=0; [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && alive=1
          printf '@D %s ' "$alive"; tr -d '\\n' < "$f"; echo
        done
        d=\(pulls)
        for p in "$d"/*.pid; do
          [ -f "$p" ] || continue
          id=$(basename "$p" .pid)
          if kill -0 "$(cat "$p")" 2>/dev/null; then echo "@P $id downloading"
          elif [ "$(cat "$d/$id.exit" 2>/dev/null)" = 0 ]; then echo "@P $id done"
          else
            why=$(grep -o '"\\(error\\|message\\)" *: *"[^"]*"' "$d/$id.log" 2>/dev/null | tail -n 1 | sed 's/^[^:]*: *"//; s/"$//')
            [ -n "$why" ] || why=$(grep -v '^[[:space:]]*$' "$d/$id.log" 2>/dev/null | tail -n 1)
            echo "@P $id failed $why"
          fi
        done
        """), retry: .idempotent, parse: parse)

    /// da's state files first, which carry bytes; Swarm's own pulls fill in the rest.
    nonisolated static func parse(_ output: String) -> [String: ModelDownload] {
        var found: [String: ModelDownload] = [:]
        for line in output.split(separator: "\n").map(String.init) {
            if line.hasPrefix("@D "), let space = line.dropFirst(3).firstIndex(of: " ") {
                let alive = line[line.index(line.startIndex, offsetBy: 3)..<space] == "1"
                guard let data = line[line.index(after: space)...].data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let model = o["model"] as? String, let raw = o["state"] as? String,
                      var state = ModelDownload.State(rawValue: raw) else { continue }
                var error = o["error"] as? String
                // A download whose process is gone without saying so ended there.
                if state == .downloading || state == .verifying, !alive { state = .failed; error = error ?? "The download stopped." }
                let download = ModelDownload(model: model, state: state, completed: (o["completedBytes"] as? NSNumber)?.int64Value,
                                             total: (o["totalBytes"] as? NSNumber)?.int64Value, error: error)
                // Of a model's editions, the one running shows.
                if found[model]?.isRunning != true { found[model] = download }
            } else if line.hasPrefix("@P ") {
                let parts = line.dropFirst(3).split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count >= 2, let state = ModelDownload.State(rawValue: parts[1]) else { continue }
                let id = parts[0]
                if let known = found[id], known.isRunning || state != .downloading { continue }
                found[id] = ModelDownload(model: id, state: state, error: state == .failed ? (parts.count > 2 ? parts[2] : "The download stopped.") : nil)
            }
        }
        return found
    }

    /// Starts `da pull` detached from the connection, its pid and exit code kept beside its log.
    static func start(_ id: String, standard: Bool) -> RemoteCommand<Void> {
        RemoteCommand(.script("""
            \(path)
            d=\(pulls); mkdir -p "$d"; rm -f "$d/\(id).exit"
            nohup sh -c 'da pull "$1" --json $2 > "$3/$1.log" 2>&1 & echo $! > "$3/$1.pid"; wait $!; echo $? > "$3/$1.exit"' \\
              sh '\(id)' '\(standard ? "--standard" : "--silver")' "$d" > /dev/null 2>&1 < /dev/null &
            """), retry: .unsent)
    }

    /// Stops the pull, Swarm's or one da's state names, and forgets Swarm's.
    static func cancel(_ id: String) -> RemoteCommand<Void> {
        RemoteCommand(.script("""
            d=\(pulls)
            [ -f "$d/\(id).pid" ] && kill "$(cat "$d/\(id).pid")" 2>/dev/null
            for f in "$HOME"/.cache/desert-ant/downloads/\(id)-*.json; do
              [ -f "$f" ] || continue
              pid=$(grep -o '"pid" *: *[0-9]*' "$f" | grep -o '[0-9]*$')
              [ -n "$pid" ] && kill "$pid" 2>/dev/null
            done
            rm -f "$d/\(id).pid" "$d/\(id).exit" "$d/\(id).log"
            """), retry: .unsent)
    }

    /// Deletes the model, every edition of it, unless a chat or a server runs it: those would
    /// download it again the next time they load it.
    static func delete(_ id: String) -> RemoteCommand<String?> {
        RemoteCommand(.script(deleteScript(id)), timeout: 60, retry: .unsent, parse: deleteProblem)
    }

    static func deleteScript(_ id: String) -> String {
        """
        \(path)
        for f in "$HOME"/.cache/desert-ant/status/*.json "$HOME"/.cache/desert-ant/servers/*.json; do
          [ -f "$f" ] || continue
          pid=${f##*/}; kill -0 "${pid%.json}" 2>/dev/null || continue
          if tr -d ' \\n' < "$f" | grep -qF '"model":"\(id)"'; then echo '\(inUse)'; exit 0; fi
        done
        da rm '\(id)' --force --json 2>&1; true
        """
    }

    private static let inUse = "@used"

    static func deleteProblem(_ output: String) -> String? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == inUse { return "A chat or server is using it." }
        if let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], o["removed"] is Bool { return nil }
        guard let line = text.split(separator: "\n").first else { return "The Desert Ant CLI didn't answer." }
        return line.hasPrefix("Error: ") ? String(line.dropFirst(7)) : String(line)
    }
}

extension DesertAntTranscripts: ModelCatalog {
    func catalog(on host: Host) async -> [AgentModel]? {
        #if DEBUG
        if DemoMode.isOn { return DemoMode.antModels }
        #endif
        guard let list = DesertAntPlugin().launchModels else { return nil }
        return try? await ConnectionPool.shared.run(list, on: host)
    }

    func downloads(on host: Host) async -> [String: ModelDownload]? {
        #if DEBUG
        if DemoMode.isOn { return DemoMode.antDownloads }
        #endif
        return try? await ConnectionPool.shared.run(DesertAntDownloads.status, on: host)
    }

    func download(_ id: String, standard: Bool, on host: Host) async -> Bool {
        guard DesertAntDownloads.isPlain(id) else { return false }
        return (try? await ConnectionPool.shared.run(DesertAntDownloads.start(id, standard: standard), on: host)) != nil
    }

    func cancelDownload(_ id: String, on host: Host) async {
        guard DesertAntDownloads.isPlain(id) else { return }
        _ = try? await ConnectionPool.shared.run(DesertAntDownloads.cancel(id), on: host)
    }

    func delete(_ id: String, on host: Host) async -> String? {
        #if DEBUG
        if DemoMode.isOn { return nil }
        #endif
        guard DesertAntDownloads.isPlain(id) else { return "Its name can't be used in a command." }
        do {
            return try await ConnectionPool.shared.run(DesertAntDownloads.delete(id), on: host)
        } catch { return "\(host.name) didn't answer." }
    }
}

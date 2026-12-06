import Foundation

/// Something an agent asks of another host, or of every host, with `swarm`: `swarm read studio/api`,
/// `swarm list --all`, `swarm hosts`. The command can't reach other hosts itself, so it writes a
/// request line to its own host's commands file; a device with Swarm open, which holds keys to every
/// host, runs it and writes the reply back to ~/.cache/swarm/replies/<id> on the asking host.
///
/// Every field is checked here before anything runs. A request names one of a few verbs, a host this
/// device has configured, and plain values; the app runs only the `swarm` command on the target host,
/// with each value quoted, so a request can never become a shell command of its own.
/// The format matches `Request` in host/SwarmTools (SwarmHost/Request.swift).
struct AgentRequest: Equatable, Sendable {
    let id: String
    let verb: String
    /// The host to run it on; nil for `hosts` and for `list` across every host.
    let host: String?
    let args: [String]
    /// The host whose commands file it came from, where the reply goes.
    let from: String

    static let commandVerb = "request"
    static let verbs: Set<String> = ["hosts", "list", "read", "send", "group", "close", "new", "usage"]
    /// The command gives up after 15 seconds, so an older request is for no one.
    static let maxAge: Double = 20
    /// Values arrive in one SSH command line on the target host, which Linux caps at 128 KB.
    static let maxArgBytes = 32_000
    /// The reply goes back in one command line too.
    static let maxReplyBytes = 60_000

    enum Invalid: Error, Equatable {
        case malformed, stale, badID, badVerb, unknownHost, badArguments
    }

    private struct Wire: Decodable {
        var id: String
        var verb: String
        var host: String?
        var args: [String]
    }

    nonisolated static func parse(_ command: HostCommands.Command, hosts: Set<String>, now: Double) -> Result<AgentRequest, Invalid> {
        guard command.verb == commandVerb,
              let data = Data(base64Encoded: command.argument.trimmingCharacters(in: .whitespaces)),
              let wire = try? JSONDecoder().decode(Wire.self, from: data) else { return .failure(.malformed) }
        guard now - command.at <= maxAge, command.at <= now + 60 else { return .failure(.stale) }
        guard isValidID(wire.id) else { return .failure(.badID) }
        guard verbs.contains(wire.verb) else { return .failure(.badVerb) }
        let from = String(command.id.prefix { $0 != "/" })
        guard hosts.contains(from) else { return .failure(.unknownHost) }
        if let host = wire.host, !hosts.contains(host) { return .failure(.unknownHost) }
        guard validArguments(wire.verb, host: wire.host, wire.args) else { return .failure(.badArguments) }
        return .success(AgentRequest(id: wire.id, verb: wire.verb, host: wire.host, args: wire.args, from: from))
    }

    /// Where to say no to a request that failed the checks, so its command stops waiting: only for a
    /// fresh request with a usable id, from a configured host.
    nonisolated static func replyTo(_ command: HostCommands.Command, hosts: Set<String>, now: Double) -> (id: String, from: String)? {
        guard command.verb == commandVerb, now - command.at <= maxAge,
              let data = Data(base64Encoded: command.argument.trimmingCharacters(in: .whitespaces)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["id"] as? String, isValidID(id) else { return nil }
        let from = String(command.id.prefix { $0 != "/" })
        return hosts.contains(from) ? (id, from) : nil
    }

    /// Letters, digits and dashes: the id names a file on the asking host.
    nonisolated static func isValidID(_ id: String) -> Bool {
        (8...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// The shape each verb takes, as the CLI sends it: a session name first, never an option.
    nonisolated static func validArguments(_ verb: String, host: String?, _ args: [String]) -> Bool {
        guard args.reduce(0, { $0 + $1.utf8.count }) <= maxArgBytes, args.count <= 256,
              !args.contains(where: { $0.contains("\0") }) else { return false }
        func isName(_ s: String) -> Bool {
            !s.isEmpty && !s.hasPrefix("-") && !s.contains(where: \.isNewline) && s.utf8.count <= 256
        }
        switch verb {
        case "hosts": return host == nil && args.isEmpty
        case "list": return args.isEmpty
        // Always as JSON: the asking command prints it, in color at a terminal.
        case "usage": return args == ["--json"]
        default: guard host != nil, let name = args.first, isName(name) else { return false }
        }
        let rest = args.dropFirst()
        switch verb {
        case "read": return rest.count == 1 && Int(rest[rest.startIndex]).map { (1...10_000).contains($0) } == true
        case "send": return rest.count == 1
        case "group": return rest.count <= 1 && !rest.contains(where: { $0.contains(where: \.isNewline) })
        case "close": return rest.isEmpty
        case "new": return validNewOptions(Array(rest))
        default: return false
        }
    }

    /// `[-d dir] [-g group] [-- command...]`, the form the CLI builds.
    nonisolated private static func validNewOptions(_ args: [String]) -> Bool {
        var i = 0
        while i < args.count {
            switch args[i] {
            case "-d", "-g":
                guard i + 1 < args.count, !args[i + 1].contains(where: \.isNewline) else { return false }
                i += 2
            case "--": return i + 1 < args.count
            default: return false
            }
        }
        return true
    }

    /// Whether running it twice would do something twice: then a dropped connection isn't retried.
    var writes: Bool { !["hosts", "list", "read", "usage"].contains(verb) }

    // MARK: - Commands

    /// Takes the request on the asking host, so when several devices have Swarm open only one runs it:
    /// `mkdir` succeeds for one of them. True when this device took it.
    nonisolated static func claim(_ id: String) -> RemoteCommand<Bool> {
        let dir = "\"$HOME/.cache/swarm/replies\""
        return RemoteCommand(.line("umask 077; mkdir -p \(dir) && if mkdir \(dir)/\(shellQuoted(id + ".claim")) 2>/dev/null; then echo claimed; fi; true"),
                             timeout: RemoteTimeout.short, retry: .unsent) { $0.contains("claimed") }
    }

    /// `swarm <args>` on the target host, with what it printed on each stream and its exit status.
    nonisolated static func run(_ args: [String], writes: Bool, timeout: Double = 12) -> RemoteCommand<Reply> {
        let quoted = args.map(shellQuoted).joined(separator: " ")
        let script = """
        e=$(mktemp "${TMPDIR:-/tmp}/swarm-request.XXXXXX") || exit 0
        o=$("$HOME/.cache/swarm/bin/swarm" \(quoted) 2>"$e" </dev/null); c=$?
        printf '%s\\n' "$c"; base64 < "$e" | tr -d '\\n'; printf '\\n%s' "$o"
        rm -f "$e"
        """
        return RemoteCommand(.script(script), timeout: timeout, retry: writes ? .unsent : .idempotent, parse: Reply.parse)
    }

    /// Writes the reply where the asking command waits for it, and clears replies no one picked up.
    nonisolated static func write(_ reply: Reply, id: String) -> RemoteCommand<Void> {
        let b64 = reply.encoded.base64EncodedString()
        let dir = "\"$HOME/.cache/swarm/replies\""
        let file = "\(dir)/\(shellQuoted(id))"
        return RemoteCommand(.line("""
        umask 077; mkdir -p \(dir) && echo \(b64) | base64 -d > \(file).new && mv \(file).new \(file); \
        find \(dir) -mindepth 1 -maxdepth 1 -mmin +60 -exec rm -rf {} + 2>/dev/null; true
        """), timeout: RemoteTimeout.short, retry: .unsent)
    }

    /// What the asking command prints: the same as `Reply` in SwarmHost.
    struct Reply: Codable, Equatable, Sendable {
        var code: Int32
        var out: String
        var err: String

        var encoded: Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return (try? encoder.encode(self)) ?? Data()
        }

        static func failure(_ message: String) -> Reply { Reply(code: 1, out: "", err: "swarm: " + message) }

        /// The run script's output: the status, stderr in base64, then stdout.
        nonisolated static func parse(_ text: String) -> Reply {
            let parts = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2, let code = Int32(parts[0].trimmingCharacters(in: .whitespaces)) else {
                return .failure("the host's swarm command didn't answer")
            }
            let err = Data(base64Encoded: String(parts[1])).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return Reply(code: code, out: parts.count > 2 ? String(parts[2]) : "", err: err)
        }

        /// Cut to fit one command line: a screen keeps its end, a list its start.
        func fitted(keepingEnd: Bool) -> Reply {
            let limit = AgentRequest.maxReplyBytes
            guard out.utf8.count + err.utf8.count > limit else { return self }
            let bytes = Array(out.utf8)
            let room = max(0, limit - err.utf8.count - 100)
            let kept = keepingEnd ? bytes.suffix(room) : bytes.prefix(room)
            let note = "swarm: the output was cut to \(room / 1000) KB"
            return Reply(code: code, out: String(decoding: kept, as: UTF8.self), err: err.isEmpty ? note : err + "\n" + note)
        }
    }

    // MARK: - Answers the app gives itself

    /// `swarm hosts`: each configured host, whether it answers, its session count, and which one asked.
    nonisolated static func hostsReply(_ hosts: [(name: String, state: SessionStore.HostState?)], from: String) -> Reply {
        let lines = hosts.map { host -> String in
            let (state, count): (String, String) = switch host.state {
            case .ok(let n): ("connected", "\(n) session\(n == 1 ? "" : "s")")
            case .failed: ("unreachable", "-")
            case .scanning, nil: ("connecting", "-")
            }
            return [host.name, state, count].joined(separator: "\t") + (host.name == from ? "\tthis machine" : "")
        }
        return Reply(code: 0, out: lines.joined(separator: "\n"), err: "")
    }

    /// `swarm usage --all`: each host's report as `swarm usage --json` printed it, or none for a host
    /// that didn't answer, in the form `HostsUsage` in host/SwarmTools reads.
    nonisolated static func usageAllReply(_ reports: [(host: String, reply: Reply?)]) -> Reply {
        let hosts: [[String: Any]] = reports.map { host, reply in
            var entry: [String: Any] = ["host": host]
            if let reply, reply.code == 0, let report = try? JSONSerialization.jsonObject(with: Data(reply.out.utf8)) {
                entry["report"] = report
            }
            return entry
        }
        let data = (try? JSONSerialization.data(withJSONObject: ["hosts": hosts], options: [.sortedKeys])) ?? Data()
        return Reply(code: 0, out: String(decoding: data, as: UTF8.self), err: "")
    }

    /// `swarm list --all`: each host's list, names as host/name, and the hosts that didn't answer.
    nonisolated static func listAllReply(_ lists: [(host: String, reply: Reply?)]) -> Reply {
        var out: [String] = [], err: [String] = []
        for (host, reply) in lists {
            guard let reply, reply.code == 0 else {
                err.append("swarm: \(host) didn't answer")
                continue
            }
            for line in reply.out.split(separator: "\n") where !line.isEmpty { out.append("\(host)/\(line)") }
        }
        let anyAnswered = lists.contains { $0.reply?.code == 0 }
        return Reply(code: anyAnswered ? 0 : 1, out: out.joined(separator: "\n"), err: err.joined(separator: "\n"))
    }
}

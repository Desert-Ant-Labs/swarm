import Foundation

/// Something for another host, asked through the Swarm app, which holds the keys to every host.
/// The CLI writes it as a line in its own host's commands file, `time~|~session~|~request~|~<base64 JSON>`;
/// a device with Swarm open runs it on the target host and writes a `Reply` to ~/.cache/swarm/replies/<id>
/// on this host. The app checks every field (`AgentRequest` in the app) and runs only the `swarm`
/// command on the target host, each value quoted.
public struct Request: Codable, Equatable, Sendable {
    public static let verb = "request"
    /// The verbs the app runs; anything else it ignores.
    public static let verbs: Set<String> = ["hosts", "list", "read", "send", "group", "close", "new", "usage"]

    public var id: String
    /// What the remote `swarm` gets, as `swarm <verb> <args...>` on the target host.
    public var verb: String
    /// The target host; nil for `hosts`, and for `list` across every host.
    public var host: String?
    public var args: [String]

    public init(id: String = Request.newID(), verb: String, host: String?, args: [String]) {
        self.id = id
        self.verb = verb
        self.host = host
        self.args = args
    }

    /// Letters, digits and dashes: it names a file on the host.
    public static func newID() -> String { UUID().uuidString.lowercased() }

    public static func isValidID(_ id: String) -> Bool {
        (8...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// The command line's argument field: base64, so no value can break the line or its fields.
    public var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self))?.base64EncodedString() ?? ""
    }

    public static func decode(_ argument: String) -> Request? {
        guard let data = Data(base64Encoded: argument.trimmingCharacters(in: .whitespaces)) else { return nil }
        return try? JSONDecoder().decode(Request.self, from: data)
    }

    /// The request for a command aimed at another host, or across every host.
    public init?(_ command: SwarmCommand) {
        switch command {
        case .hosts: self.init(verb: "hosts", host: nil, args: [])
        case .list(true, _): self.init(verb: "list", host: nil, args: [])
        // Always as JSON: the asking command prints it, in color when it's a terminal.
        case .usage(true, _, _): self.init(verb: "usage", host: nil, args: ["--json"])
        case let .usage(false, host?, _): self.init(verb: "usage", host: host, args: ["--json"])
        default:
            guard let host = command.host else { return nil }
            let args = command.onTargetHost.localArguments
            self.init(verb: args[0], host: host, args: Array(args.dropFirst()))
        }
    }

    public func line(at t: Int, session: String) -> String {
        CommandsLine.make(at: t, session: session, verb: Self.verb, argument: encoded)
    }
}

/// What the app ran for a request printed, and its exit status.
public struct Reply: Codable, Equatable, Sendable {
    public var code: Int32
    public var out: String
    public var err: String

    public init(code: Int32, out: String, err: String) {
        self.code = code
        self.out = out
        self.err = err
    }

    public var encoded: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data) -> Reply? { try? JSONDecoder().decode(Reply.self, from: data) }
}

/// Sends a request and waits for its reply.
public enum RequestClient {
    public enum Failure: Error, Equatable {
        /// No device took the request: Swarm isn't running anywhere that follows this host.
        case noApp
        /// A device took it, but the target host didn't answer in time.
        case slow(host: String?)
        case cannotWrite
    }

    public static let timeout: Double = 15

    public static func send(_ request: Request, session: String, paths: Paths, timeout: Double = timeout,
                            now: () -> Date = Date.init) -> Result<Reply, Failure> {
        Files.ensurePrivateDirectory(paths.cache)
        Files.ensurePrivateDirectory(paths.replies)
        let reply = paths.reply(request.id), claim = paths.claim(request.id)
        defer {
            unlink(reply)
            rmdir(claim)
        }
        do {
            try CommandsLine.append(request.line(at: Int(now().timeIntervalSince1970), session: session), paths: paths)
        } catch {
            return .failure(.cannotWrite)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let data = FileManager.default.contents(atPath: reply), let answer = Reply.decode(data) {
                return .success(answer)
            }
            usleep(100_000)
        }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: claim, isDirectory: &isDir) ? .failure(.slow(host: request.host)) : .failure(.noApp)
    }

    public static func message(_ failure: Failure) -> String {
        switch failure {
        case .noApp: "Swarm isn't open on any device"
        case .slow(let host): "Swarm took the request, but \(host ?? "a host") didn't answer in time"
        case .cannotWrite: "can't write to ~/.cache/swarm/commands"
        }
    }
}

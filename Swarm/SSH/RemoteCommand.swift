import Foundation

/// A command for a host, written once with its policy: how long it may take, whether it's safe
/// to run again after a failure, and how to read what it prints. `ConnectionPool.run` carries
/// the policy out, so no call site picks a timeout or a retry on its own.
struct RemoteCommand<Output: Sendable>: Sendable {
    typealias Body = RemoteBody
    typealias Retry = RemoteRetry

    let body: Body
    /// Seconds from the call to the output, waiting for a channel slot included.
    let timeout: Double
    let retry: Retry
    /// Reads the output. It runs off the main actor and off the pool, so a big output such
    /// as a scan doesn't hold up the app or other hosts' commands.
    let parse: @Sendable (String) -> Output

    init(_ body: Body, timeout: Double = RemoteTimeout.standard, retry: Retry, parse: @escaping @Sendable (String) -> Output) {
        self.body = body
        self.timeout = timeout
        self.retry = retry
        self.parse = parse
    }

    /// What the host's login shell is given.
    var shellLine: String { body.shellLine }
}

extension RemoteCommand where Output == String {
    /// A command whose output is wanted as it is.
    init(_ body: Body, timeout: Double = RemoteTimeout.standard, retry: Retry) {
        self.init(body, timeout: timeout, retry: retry) { $0 }
    }
}

extension RemoteCommand where Output == Void {
    /// A command run for what it does, not for what it prints.
    init(_ body: Body, timeout: Double = RemoteTimeout.standard, retry: Retry) {
        self.init(body, timeout: timeout, retry: retry) { _ in }
    }
}

/// What a `RemoteCommand` runs. Outside the generic type, so commands of any output share it.
enum RemoteBody: Sendable, Equatable {
    /// One shell line, run by the host's login shell. Values in it go through `shellQuoted`.
    case line(String)
    /// A script, sent base64-encoded through `sh`, so it runs the same under any login shell
    /// and needs no quoting.
    case script(String)

    /// What the host's login shell is given. A script goes as base64, which needs no quoting.
    var shellLine: String {
        switch self {
        case .line(let line): line
        case .script(let script): "echo \(Data(script.utf8).base64EncodedString()) | base64 -d | sh"
        }
    }
}

/// When a failed run goes again, once, on a fresh connection.
enum RemoteRetry: Sendable, Equatable {
    /// Only when the command never reached the host. For anything that writes, such as keys
    /// to a pane or a line in a log, which must not happen twice.
    case unsent
    /// Also when the connection died while it ran. For reads, which are harmless to repeat.
    case idempotent
}

/// Shared timeouts, in seconds. A generic type can't hold static stored values, so they live here.
enum RemoteTimeout {
    /// Most commands: a slow host answers well within it, a dead one is found by the keepalive.
    static let standard: Double = 20
    /// Small writes the app can send again later, such as a state log line.
    static let short: Double = 10
}

/// A script that keeps printing, such as `tail -F`, followed over its own channel.
struct RemoteStream: Sendable, Equatable {
    let script: String
    /// Seconds without any output after which the stream counts as dead: the connection is
    /// checked and the stream fails. Nil for a stream that may stay quiet for good.
    let silence: Double?

    init(script: String, silence: Double? = nil) {
        self.script = script
        self.silence = silence
    }
}

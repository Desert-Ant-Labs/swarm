import os
import Foundation
import Citadel
import NIOCore
import NIOSSH

/// One live SSH connection per host, shared by scans, terminals and file access,
/// so each use costs a channel rather than a handshake.
actor ConnectionPool {
    static let shared = ConnectionPool()

    enum Timeouts {
        static let connect: Double = 12
        static let command: Double = 20
    }

    private var clients: [String: SSHClient] = [:]
    private var pending: [String: Task<SSHClient, Error>] = [:]
    /// Each host's SFTP channel, with the connection it runs on.
    private var sftpChannels: [String: (client: ObjectIdentifier, sftp: SFTPClient)] = [:]
    private var sftpPending: [String: Task<SFTPClient, Error>] = [:]
    private var credential: (@Sendable () async -> KeyStore.Credential?)?

    func configure(credential: @escaping @Sendable () async -> KeyStore.Credential?) { self.credential = credential }

    /// The host's pooled client, connecting if needed. The handshake gets its own timeout since
    /// TCP's doesn't cover it; the disconnect handler holds only the client's identity, since
    /// Citadel keeps that closure on the client and would otherwise never free it.
    func client(for host: Host) async throws -> SSHClient {
        #if DEBUG
        if DemoMode.isOn { throw SwarmError.unreachable(host.name) }
        #endif
        if let c = clients[host.name], c.isConnected { return c }
        clients[host.name] = nil
        if let task = pending[host.name] { return try await task.value }

        let validator = TrustOnFirstUse(hostName: host.name)
        let credential = self.credential

        let task = Task<SSHClient, Error> {
            var keys: [NIOSSHPrivateKey] = []
            do { keys.append(try DeviceKey.privateKey()) } catch {
                Logger.ssh.error("device key: \(String(describing: error), privacy: .public)")
            }
            if let old = await credential?(), let key = try? old.privateKey() { keys.append(key) }
            let offers = KeyOffers(user: host.user, keys: keys)
            var settings = SSHClientSettings(
                host: host.address,
                port: host.port,
                authenticationMethod: { .custom(offers) },
                hostKeyValidator: .custom(validator)
            )
            settings.connectTimeout = .seconds(6)
            return try await withTimeout(Timeouts.connect, late: { client in Task { try? await client.close() } }) {
                try await SSHClient.connect(to: settings)
            }
        }
        pending[host.name] = task
        defer { pending[host.name] = nil }
        do {
            let client = try await task.value
            clients[host.name] = client
            let name = host.name
            let id = ObjectIdentifier(client)
            client.onDisconnect { [weak self] in
                Task { await self?.forget(name, id: id) }
            }
            return client
        } catch {
            throw SwarmError.from(error, host: host)
        }
    }

    private func forget(_ name: String, id: ObjectIdentifier) {
        if let c = clients[name], ObjectIdentifier(c) == id { clients[name] = nil }
    }

    /// Runs a command and returns stdout. Retries once on a fresh connection only when the
    /// command never reached the host, so a message can't be typed twice; a timeout drops the connection.
    func run(_ command: String, on host: Host, timeout: Double = Timeouts.command) async throws -> String {
        do {
            return try await runOnce(command, on: host, timeout: timeout)
        } catch let error as SSHClient.CommandFailed {
            throw SwarmError.commandFailed(code: error.exitCode)
        } catch let error where Self.neverStarted(error) {
            drop(host)
            do {
                return try await runOnce(command, on: host, timeout: timeout)
            } catch let again as SSHClient.CommandFailed {
                throw SwarmError.commandFailed(code: again.exitCode)
            } catch let again as NotStarted {
                throw SwarmError.from(again.underlying, host: host)
            } catch is TimeoutError {
                drop(host)
                throw SwarmError.unreachable(host.name)
            } catch {
                throw SwarmError.from(error, host: host)
            }
        } catch is TimeoutError {
            drop(host)
            throw SwarmError.unreachable(host.name)
        } catch let error as CancellationError where !Task.isCancelled {
            // Cancelled with nobody cancelling: the channel closed under the command, so the
            // connection is likely gone. The next command connects again.
            drop(host)
            throw error
        }
    }

    /// Starts a script that keeps printing, such as `tail -F`, and returns its output as it comes.
    /// Stopping the read closes the channel.
    func follow(_ script: String, on host: Host) async throws -> AsyncThrowingStream<ExecCommandOutput, Error> {
        let client = try await client(for: host)
        return try await client.executeFollowingCommand(Self.command(running: script))
    }

    /// Runs a script base64-encoded through sh, so it behaves the same under any login shell with no quoting issues.
    func runScript(_ script: String, on host: Host, timeout: Double = Timeouts.command) async throws -> String {
        try await run(Self.command(running: script), on: host, timeout: timeout)
    }

    nonisolated static func command(running script: String) -> String {
        "echo \(Data(script.utf8).base64EncodedString()) | base64 -d | sh"
    }

    private func runOnce(_ command: String, on host: Host, timeout: Double) async throws -> String {
        let client: SSHClient
        do {
            client = try await self.client(for: host)
        } catch {
            throw NotStarted(underlying: error)
        }
        let buffer = try await withTimeout(timeout) { try await client.executeCommand(command) }
        return Self.droppingExitCodes(String(buffer: buffer))
    }

    /// Drops a trailing line of terminal-reset escape codes that some shells print on exit,
    /// even without a terminal, so it isn't read as output.
    static func droppingExitCodes(_ out: String) -> String {
        let pattern = #"(?:\x1B(?:\[[?<>=]?[0-9;]*[A-Za-z~]|[=>]))+\s*$"#
        guard let range = out.range(of: pattern, options: .regularExpression),
              range.lowerBound == out.startIndex || out[out.index(before: range.lowerBound)] == "\n" else { return out }
        return String(out[..<range.lowerBound])
    }

    /// Failures that mean the command was never sent to the host.
    private static func neverStarted(_ error: Error) -> Bool {
        if error is NotStarted { return true }
        if let e = error as? CitadelError, case .channelCreationFailed = e { return true }
        if let e = error as? SSHClientError, case .channelCreationFailed = e { return true }
        return false
    }

    /// The host's SFTP channel, opened once per connection and shared by every file request.
    /// A channel per request left some open on the host when many opened at once, such as a
    /// README's images, until the host refused more channels and the rest failed.
    func sftp(for host: Host) async throws -> SFTPClient {
        do {
            let client = try await client(for: host)
            let id = ObjectIdentifier(client)
            if let open = sftpChannels[host.name], open.client == id, open.sftp.isActive { return open.sftp }
            if let task = sftpPending[host.name] { return try await task.value }
            let task = Task { try await withTimeout(Timeouts.connect, late: { sftp in Task { try? await sftp.close() } }) { try await client.openSFTP() } }
            sftpPending[host.name] = task
            defer { sftpPending[host.name] = nil }
            let sftp = try await task.value
            if let old = sftpChannels[host.name]?.sftp { Task { try? await old.close() } }
            sftpChannels[host.name] = (id, sftp)
            return sftp
        } catch is TimeoutError {
            drop(host)
            throw SwarmError.unreachable(host.name)
        }
    }

    /// Closes a host's SFTP channel after it failed, so the next request opens a new one.
    func resetSFTP(_ host: Host) {
        if let open = sftpChannels.removeValue(forKey: host.name) { Task { try? await open.sftp.close() } }
    }

    func drop(_ host: Host) {
        sftpChannels[host.name] = nil
        if let c = clients.removeValue(forKey: host.name) {
            Task { try? await c.close() }
        }
    }

    func dropAll() {
        for (_, c) in clients { Task { try? await c.close() } }
        clients.removeAll()
        sftpChannels.removeAll()
    }
}

enum SwarmError: LocalizedError {
    case unreachable(String)
    case hostKeyChanged(String)
    case authFailed(String)
    case commandFailed(code: Int)
    case other(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let h): "Can't reach \(h). Is Tailscale on?"
        case .hostKeyChanged(let h): "\(h)'s host key changed since the first connection. Forget it in Settings if that's expected."
        case .authFailed(let h): "\(h) doesn't know this device yet. Allow it from a device that has access."
        case .commandFailed(let code): "The command failed with exit code \(code)."
        case .other(let s): s
        }
    }

    /// A short label for the host header in the session list.
    var shortLabel: String {
        switch self {
        case .unreachable: "offline"
        case .hostKeyChanged: "host key changed"
        case .authFailed: "key refused"
        case .commandFailed: "error"
        case .other: "error"
        }
    }

    /// Maps a connection error to a user-facing one, logging unknown errors before calling them unreachable.
    static func from(_ error: Error, host: Host) -> SwarmError {
        if let e = error as? SwarmError { return e }
        if let e = error as? NotStarted { return from(e.underlying, host: host) }
        if error is TimeoutError { return .unreachable(host.name) }
        if error is InvalidHostKey || error is HostKeyMismatch { return .hostKeyChanged(host.name) }
        if isAuthFailure(error) { return .authFailed(host.name) }
        if let e = error as? KeyStore.KeyError { return .other(e.localizedDescription) }
        let text = String(describing: error)
        Logger.ssh.error("\(host.name, privacy: .public): \(text, privacy: .public)")
        return .unreachable(host.name)
    }

    /// Citadel errors that mean the host refused the key.
    private static func isAuthFailure(_ error: Error) -> Bool {
        if error is AuthenticationFailed { return true }
        if let e = error as? SSHClientError {
            switch e {
            case .allAuthenticationOptionsFailed, .unsupportedPasswordAuthentication,
                 .unsupportedPrivateKeyAuthentication, .unsupportedHostBasedAuthentication: return true
            default: return false
            }
        }
        if let e = error as? CitadelError, case .unauthorized = e { return true }
        return false
    }
}

struct HostKeyMismatch: Error {}
struct TimeoutError: Error {}
/// Wraps a failure from before a command was sent, so `run` knows a retry is safe.
private struct NotStarted: Error { let underlying: Error }

/// Runs `operation`, cancelling it and throwing `TimeoutError` after `seconds`. Returns on time
/// even when the operation ignores cancellation. A result that comes after the caller has gone
/// goes to `late`, to close what it opened, such as a connection or a channel.
func withTimeout<T: Sendable>(_ seconds: Double, late: (@Sendable (T) -> Void)? = nil,
                              _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    let race = TimeoutRace<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            race.start(continuation,
                       work: Task {
                           // Cancelled before it began: nothing is sent, such as keys to a pane.
                           guard !race.isOver else { return }
                           let result = await outcome(of: operation)
                           if !race.finish(with: result), case .success(let value) = result { late?(value) }
                       },
                       clock: Task {
                           try? await Task.sleep(for: .seconds(seconds))
                           if race.finish(with: .failure(TimeoutError())) {
                               Logger.ssh.notice("timed out after \(seconds)s")
                           }
                       })
        }
    } onCancel: {
        race.finish(with: .failure(CancellationError()))
    }
}

/// The first of a command, its clock, or a cancel resumes the caller, at once: a task group
/// waits for every child, so a command that ignores cancellation held its timeout forever.
/// The work still running when the race ends is cancelled and left to finish on its own.
private final class TimeoutRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var early: Result<T, Error>?
    private var tasks: [Task<Void, Never>] = []

    func start(_ continuation: CheckedContinuation<T, Error>, work: Task<Void, Never>, clock: Task<Void, Never>) {
        lock.lock()
        if let early {
            lock.unlock()
            work.cancel(); clock.cancel()
            continuation.resume(with: early)
            return
        }
        self.continuation = continuation
        tasks = [work, clock]
        lock.unlock()
    }

    var isOver: Bool {
        lock.lock(); defer { lock.unlock() }
        return early != nil
    }

    /// Resumes the caller with `result` if nothing has yet. True when this call ended the race.
    @discardableResult
    func finish(with result: Result<T, Error>) -> Bool {
        lock.lock()
        guard early == nil else { lock.unlock(); return false }
        early = result
        let continuation = self.continuation, tasks = self.tasks
        self.continuation = nil
        self.tasks = []
        lock.unlock()
        for t in tasks { t.cancel() }
        continuation?.resume(with: result)
        return true
    }
}

private func outcome<T>(of body: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}

/// Offers this device's key, then the old shared key while one is left, one per attempt.
final class KeyOffers: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let user: String
    private var keys: [NIOSSHPrivateKey]

    init(user: String, keys: [NIOSSHPrivateKey]) {
        self.user = user
        self.keys = keys
    }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        guard availableMethods.contains(.publicKey), !keys.isEmpty else {
            nextChallengePromise.fail(SSHClientError.allAuthenticationOptionsFailed)
            return
        }
        let key = keys.removeFirst()
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
    }
}

/// Trusts each host's key on first sight and refuses a different one afterward, like known_hosts.
struct TrustOnFirstUse: NIOSSHClientServerAuthenticationDelegate, Sendable {
    let hostName: String

    static func key(for host: String) -> String { DefaultsKey.hostKey(host: host) }

    /// Host keys saved into the build by scripts/keys.sh pin, `name type base64` per line:
    /// a pinned host is only trusted with one of its own keys, from the first connection on.
    static let pinned: [String: Set<String>] = {
        guard let url = Bundle.main.url(forResource: "HostKeys", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var keys: [String: Set<String>] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 3 else { continue }
            keys[String(parts[0]), default: []].insert("\(parts[1]) \(parts[2])")
        }
        return keys
    }()

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        if let pinned = Self.pinned[hostName] {
            if pinned.contains(presented) { validationCompletePromise.succeed(()) } else { validationCompletePromise.fail(HostKeyMismatch()) }
            return
        }
        let defaults = UserDefaults.standard
        if let known = defaults.string(forKey: Self.key(for: hostName)) {
            if known == presented {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(HostKeyMismatch())
            }
        } else {
            defaults.set(presented, forKey: Self.key(for: hostName))
            validationCompletePromise.succeed(())
        }
    }

    static func forget(_ host: String) {
        UserDefaults.standard.removeObject(forKey: key(for: host))
    }

    /// Moves a host's remembered key to its new name, replacing any key stored there.
    static func move(from old: String, to new: String) {
        let defaults = UserDefaults.standard
        let known = defaults.string(forKey: key(for: old))
        defaults.removeObject(forKey: key(for: old))
        if let known { defaults.set(known, forKey: key(for: new)) } else { defaults.removeObject(forKey: key(for: new)) }
    }
}

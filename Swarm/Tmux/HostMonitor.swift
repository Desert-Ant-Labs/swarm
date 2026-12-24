import Foundation
import os

/// What a `HostMonitor` learns about its host.
enum HostEvent: Sendable {
    /// A scan. `number` orders scans: one numbered below a scan already taken in is older and
    /// is dropped, such as a poll that finished after the stream's next scan.
    case scanned(HostScan.Snapshot, number: Int)
    case failed(SwarmError, number: Int)
    /// A command an agent sent with `swarm`, passed on once.
    case command(HostCommands.Command)
    /// How scans arrive now.
    case feed(HostMonitor.Feed)
}

/// One host's watch: its scans and the commands its agents send, emitted as `HostEvent`s that
/// `SessionStore` merges. Scans come from a loop on the host that prints one only when
/// something changed (`HostScan.stream`), within about two seconds and with nothing sent while
/// nothing changes. When that stream fails or goes quiet, the monitor polls every `interval`
/// seconds and tries the stream again later.
///
/// It owns where the host's state log has been read to: scans arrive here in order, so the
/// cursor always matches what was emitted, and a scan that overlaps the stream skips the log.
actor HostMonitor {
    enum Feed: Sendable, Equatable {
        case streaming
        case polling
    }

    let name: String
    nonisolated let events: AsyncStream<HostEvent>
    private let continuation: AsyncStream<HostEvent>.Continuation
    private let resolve: @MainActor @Sendable (String) -> Host?
    private let interval: @MainActor @Sendable () -> Double
    private let pool = ConnectionPool.shared

    private var scanning: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    /// The poll under way; another request joins it.
    private var polling: Task<HostEvent?, Never>?
    private var feed = Feed.polling
    private var pace: HostScan.Pace
    /// The stream being read, so a new pace can start it over.
    private var following: Task<Void, Never>?
    private var cursor: StateLog.Cursor?
    /// Numbers scans in the order they were started.
    private var scans = 0

    /// When the stream may be tried again, and how many tries in a row ended early.
    private var streamAfter = ContinuousClock.now
    private var streamFailures = 0

    /// Commands passed on, so each runs once, and the time of the last; a reconnect passes on
    /// only what came after.
    private var commandsSince: Double
    private var commandsRun: Set<String> = []

    init(name: String, resolve: @escaping @MainActor @Sendable (String) -> Host?, interval: @escaping @MainActor @Sendable () -> Double, pace: HostScan.Pace) {
        self.name = name
        self.pace = pace
        self.resolve = resolve
        self.interval = interval
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
        commandsSince = Self.launched - HostCommands.window
    }

    /// When the app started: a command older than `HostCommands.window` before it was for another launch.
    private static let launched = Date.now.timeIntervalSince1970

    deinit { continuation.finish() }

    // MARK: - Control

    /// Watches the host's sessions until `stopScanning`.
    func startScanning() {
        guard scanning == nil else { return }
        scanning = Task { await runScans() }
    }

    func stopScanning() {
        scanning?.cancel()
        scanning = nil
        following?.cancel()
        setFeed(.polling)
    }

    /// How often the host looks. The stream starts over with the new pace, which also brings a
    /// scan at once, as someone coming back to the app wants.
    func setPace(_ new: HostScan.Pace) {
        guard new != pace else { return }
        pace = new
        following?.cancel()
    }

    /// Follows the commands agents send until `stopCommands`.
    func startCommands() {
        guard watching == nil else { return }
        watching = Task { await runCommands() }
    }

    func stopCommands() {
        watching?.cancel()
        watching = nil
    }

    /// Stops everything and ends the events, for a host that was removed.
    func finish() {
        stopScanning()
        stopCommands()
        continuation.finish()
    }

    // MARK: - Scans

    /// Scans now, or joins the poll under way, and returns what it found. The same event also
    /// goes out on `events`; its number lets the store take it in once.
    func scan() async -> HostEvent? {
        if let polling { return await polling.value }
        let task = Task { await poll() }
        polling = task
        let event = await task.value
        polling = nil
        return event
    }

    private func poll() async -> HostEvent? {
        guard let host = await resolve(name) else { return nil }
        scans += 1
        let number = scans
        // While the stream runs it reads the log; a scan alongside it leaves the log alone, or
        // the same lines would be read twice.
        let log: HostScan.LogRead = following != nil ? .skip : .from(cursor)
        let event: HostEvent
        do {
            let snapshot = try await pool.run(HostScan.command(host: name, sockets: host.sockets, log: log), on: host)
            if case .from = log, let read = snapshot.log?.read { cursor = read.cursor }
            event = .scanned(snapshot, number: number)
        } catch {
            event = .failed(error as? SwarmError ?? .unreachable(name), number: number)
        }
        continuation.yield(event)
        return event
    }

    /// Follows the stream while it works and polls while it doesn't.
    private func runScans() async {
        while !Task.isCancelled {
            if ContinuousClock.now >= streamAfter, let host = await resolve(name) {
                // A poll under way read the log from the same cursor: let it finish first.
                _ = await polling?.value
                guard !Task.isCancelled else { return }
                let started = pace
                let task = Task { await follow(host) }
                following = task
                await task.joined()
                if following == task { following = nil }
                guard !Task.isCancelled else { return }
                if pace != started { continue }
            }
            let failed: Bool
            if case .failed = await scan() { failed = true } else { failed = false }
            // Back from an outage: the stream likely failed for the same reason, so try it now.
            if !failed, streamFailures > 0, lastPollFailed { streamAfter = .now }
            lastPollFailed = failed
            try? await Task.sleep(for: .seconds(await interval()))
        }
    }

    private var lastPollFailed = false

    /// How long the stream waits after ending early, by early endings in a row.
    private static let streamBackoff: [Double] = [10, 30, 60, 120, 300]
    /// A stream that ran this long ended for an ordinary reason, such as its lifetime, and
    /// starts again at once.
    private static let healthyStream: Duration = .seconds(60)

    /// Reads the stream until it ends, emitting each scan.
    private func follow(_ host: Host) async {
        let pace = pace
        let started = ContinuousClock.now
        var frames = ScanFrames()
        do {
            let output = try await pool.follow(HostScan.stream(sockets: host.sockets, log: cursor, pace: pace), on: host)
            for try await chunk in output {
                guard case .stdout(let buffer) = chunk else { continue }
                for case .scan(let out) in frames.feed(buffer.readableBytesView) {
                    setFeed(.streaming)
                    scans += 1
                    let snapshot = HostScan.Snapshot(parsing: out, host: name, readLog: true)
                    if let read = snapshot.log?.read { cursor = read.cursor }
                    continuation.yield(.scanned(snapshot, number: scans))
                }
            }
        } catch {
            if !Task.isCancelled { Logger.scan.notice("\(self.name, privacy: .public): stream ended: \(String(describing: error), privacy: .public)") }
        }
        // Ended on purpose: the next one starts at once and shows whether the host still streams.
        if Task.isCancelled { return }
        setFeed(.polling)
        if ContinuousClock.now - started >= Self.healthyStream {
            streamFailures = 0
            streamAfter = .now
        } else {
            streamAfter = .now + .seconds(Self.streamBackoff[min(streamFailures, Self.streamBackoff.count - 1)])
            streamFailures += 1
        }
    }

    private func setFeed(_ new: Feed) {
        guard feed != new else { return }
        feed = new
        continuation.yield(.feed(new))
    }

    // MARK: - Commands

    /// Follows the host's commands file, starting over a few seconds after each end.
    private func runCommands() async {
        while !Task.isCancelled {
            if let host = await resolve(name) {
                do {
                    var pending: [UInt8] = []
                    for try await chunk in try await pool.follow(HostCommands.stream, on: host) {
                        guard case .stdout(let buffer) = chunk else { continue }
                        pending.append(contentsOf: buffer.readableBytesView)
                        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                            let line = String(decoding: pending[..<end], as: UTF8.self)
                            pending.removeSubrange(...end)
                            if let command = HostCommands.parse(Substring(line), host: name) { received(command) }
                        }
                    }
                } catch {}
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// Passes a command on once, if it came after the last one passed on, or shortly before launch.
    private func received(_ command: HostCommands.Command) {
        guard command.at >= commandsSince, commandsRun.insert(command.line).inserted else { return }
        if commandsRun.count > 500 { commandsRun = [command.line] }
        commandsSince = command.at
        continuation.yield(.command(command))
    }
}

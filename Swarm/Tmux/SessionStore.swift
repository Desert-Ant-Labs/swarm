import Foundation
import Observation
import os

/// Every tmux session on every host, kept fresh while the app is open.
/// Starts from the cached last scan; each host's answer replaces its rows as it arrives.
@MainActor
@Observable
final class SessionStore {
    private enum Timing {
        static let supervisorInterval: Duration = .seconds(2)
        static let fallbackScanInterval: Double = 6
        static let scanTimeout: Double = 40
        /// How long a failing host keeps its rows.
        static let staleHostRemoval: TimeInterval = 600
        static let publishDelay: Duration = .milliseconds(400)
    }

    private(set) var sessions: [TmuxSession] = []
    private(set) var hostState: [String: HostState] = [:]
    private(set) var lastScan: Date?
    private(set) var isScanning = false

    /// Whether the row comes from an earlier scan because its host hasn't answered since launch or is unreachable.
    func isStale(_ s: TmuxSession) -> Bool {
        switch hostState[s.host] {
        case .ok: false
        default: true
        }
    }

    enum HostState: Equatable {
        case scanning
        case ok(Int)
        case failed(String)
    }

    private let hosts: HostStore
    private let pool = ConnectionPool.shared
    private var supervisorTask: Task<Void, Never>?
    private var interval: () -> Double
    let marks: SessionMarks
    @ObservationIgnored private let log: StateLog
    /// Called once a burst of host answers settles, for notifications and the Live Activity.
    @ObservationIgnored var onPublish: ((SessionStore) -> Void)?
    /// The session selected in the list, which new sessions go after.
    @ObservationIgnored var selected: (() -> String?)?
    /// The session each just-started one was started from, to list it right after.
    @ObservationIgnored var startedFrom: [String: String] = [:]
    /// Hosts given the `swarm` command and skill this launch.
    @ObservationIgnored private var kitted: Set<String> = []
    /// The push script last written to each host, so it's only sent again when it changes.
    @ObservationIgnored private var pushWritten: [String: String] = [:]

    init(hosts: HostStore, interval: @escaping () -> Double) {
        self.hosts = hosts
        self.interval = interval
        let marks = SessionMarks()
        let log = StateLog(hosts: hosts, marks: marks)
        self.marks = marks
        self.log = log
        marks.share = { [weak log] host, line in log?.share(host, line) }
        log.arrange = { [weak self] in self?.arrange() }
        loadCache()
    }

    // MARK: - Polling

    /// One scan loop per host, so a slow or unreachable machine delays only its own rows.
    private var hostLoops: [String: Task<Void, Never>] = [:]
    /// The scan under way per host; a second request joins it.
    private var inFlight: [String: Task<Void, Never>] = [:]
    /// When each host's scans started failing; its rows stay through a brief outage.
    private var failingSince: [String: Date] = [:]
    private var publishing: Task<Void, Never>?
    /// One watch per host on the commands agents send with `swarm`. The Mac keeps them while
    /// in the background, so a file an agent opens is there when you come back.
    @ObservationIgnored private var commandLoops: [String: Task<Void, Never>] = [:]
    /// Called with each command an agent sends, once.
    @ObservationIgnored var onCommand: @MainActor (HostCommands.Command) -> Void = { _ in }
    /// Per host, the time of the last command run; a reconnect runs only what came after.
    @ObservationIgnored private var commandsSince: [String: Double] = [:]
    @ObservationIgnored private var commandsRun: Set<String> = []
    @ObservationIgnored private let launched = Date.now.timeIntervalSince1970

    func startPolling() {
        #if DEBUG
        if DemoMode.isOn { return }
        #endif
        guard supervisorTask == nil else { return }
        supervisorTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.syncHostLoops()
                try? await Task.sleep(for: Timing.supervisorInterval)
            }
        }
    }

    func stopPolling() {
        supervisorTask?.cancel()
        supervisorTask = nil
        hostLoops.values.forEach { $0.cancel() }
        hostLoops = [:]
        #if os(iOS)
        commandLoops.values.forEach { $0.cancel() }
        commandLoops = [:]
        #endif
    }

    /// Starts a loop for each new host and stops those of removed hosts.
    private func syncHostLoops() {
        let names = Set(hosts.hosts.map(\.name))
        for (name, task) in hostLoops where !names.contains(name) {
            task.cancel()
            hostLoops[name] = nil
        }
        for (name, task) in commandLoops where !names.contains(name) {
            task.cancel()
            commandLoops[name] = nil
        }
        dropRemovedHosts()
        for host in hosts.hosts where hostLoops[host.name] == nil {
            let name = host.name
            hostLoops[name] = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.scan(name)
                    try? await Task.sleep(for: .seconds(self?.interval() ?? Timing.fallbackScanInterval))
                }
            }
        }
        for host in hosts.hosts where commandLoops[host.name] == nil {
            let name = host.name
            commandLoops[name] = Task { [weak self] in
                while !Task.isCancelled {
                    if let host = self?.hosts.host(named: name) {
                        try? await HostCommands.watch(host) { self?.received($0, from: name) }
                    }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    /// Runs a command once, if it came after the last one run from its host, or shortly before launch.
    private func received(_ command: HostCommands.Command, from host: String) {
        let since = commandsSince[host] ?? launched - HostCommands.window
        guard command.at >= since, commandsRun.insert(command.line).inserted else { return }
        if commandsRun.count > 500 { commandsRun = [command.line] }
        commandsSince[host] = command.at
        onCommand(command)
    }

    /// Scans every host in parallel and returns once each has answered or failed.
    func refresh() async {
        isScanning = true
        defer { isScanning = false }
        dropRemovedHosts()
        await withTaskGroup(of: Void.self) { group in
            for host in hosts.hosts {
                let name = host.name
                group.addTask { await self.scan(name) }
            }
        }
    }

    /// Scans one host, or joins the scan already under way.
    func scan(_ name: String) async {
        if let running = inFlight[name] {
            await running.value
            return
        }
        let task = Task { await self.performScan(name) }
        inFlight[name] = task
        await task.value
        inFlight[name] = nil
    }

    private func performScan(_ name: String) async {
        guard let host = hosts.host(named: name) else { return }
        if hostState[name] == nil { hostState[name] = .scanning }
        do {
            let out = try await pool.runScript(HostScan.script(sockets: host.sockets), on: host, timeout: Timing.scanTimeout)
            let found = await Task.detached(priority: .utility) { HostScan.parse(out, host: name) }.value
            let shared = StateLog.parse(out, host: name)
            log.merge(shared, host: name)
            // A session an agent just started goes under the agent's session.
            let known = Set(marks.order)
            for (id, (anchor, t)) in shared.from where !known.contains(id) && Date.now.timeIntervalSince1970 - t < 300 {
                startedFrom[id] = anchor
            }
            apply(found, host: host)
        } catch {
            markHostFailed(name, error)
        }
        lastScan = .now
        arrange()
        publishSoon()
    }

    private func apply(_ found: [TmuxSession], host: Host) {
        let name = host.name
        if machines[name] == nil { detectMachine(host) }
        if kitted.insert(name).inserted, let script = HostKit.installScript() {
            Task { _ = try? await pool.runScript(script, on: host, timeout: 20) }
        }
        #if os(iOS)
        // This phone's push token and settings, written again whenever either changes.
        if let script = Push.shared.hostScript(host: name), pushWritten[name] != script {
            pushWritten[name] = script
            Task {
                do { _ = try await pool.runScript(script, on: host, timeout: 20) } catch { pushWritten[name] = nil }
            }
        }
        #endif
        marks.meet(found)
        marks.noteScreens(found, host: name)
        failingSince[name] = nil
        // One write, and none when nothing changed: every write redraws the list and the open session.
        let updated = sessions.filter { $0.host != name } + found
        if updated != sessions { sessions = updated }
        if hostState[name] != .ok(found.count) { hostState[name] = .ok(found.count) }
    }

    /// Keeps a failing host's rows, dimmed, until it has failed for `staleHostRemoval`.
    private func markHostFailed(_ name: String, _ error: Error) {
        let label = (error as? SwarmError)?.shortLabel ?? "offline"
        Logger.scan.error("\(name, privacy: .public): \(String(describing: error), privacy: .public)")
        hostState[name] = .failed(label)
        let since = failingSince[name] ?? .now
        failingSince[name] = since
        if Date.now.timeIntervalSince(since) > Timing.staleHostRemoval { sessions.removeAll { $0.host == name } }
    }

    private func dropRemovedHosts() {
        let names = Set(hosts.hosts.map(\.name))
        if sessions.contains(where: { !names.contains($0.host) }) { sessions.removeAll { !names.contains($0.host) } }
        hostState = hostState.filter { names.contains($0.key) }
    }

    /// Saves the cache and calls `onPublish` once a burst of host answers settles.
    private func publishSoon() {
        publishing?.cancel()
        publishing = Task { [weak self] in
            try? await Task.sleep(for: Timing.publishDelay)
            guard let self, !Task.isCancelled else { return }
            saveCache()
            onPublish?(self)
        }
    }

    /// Sorts sessions by the saved order, new ones right after the selected session (else
    /// on top of the unplaced), and forgets sessions gone from hosts that answered.
    private func arrange() {
        let known = Set(marks.order)
        let fresh = sessions.filter { !known.contains($0.id) }.sorted { $0.created > $1.created }
        if !fresh.isEmpty {
            let at: Int
            // A session started from another (New Terminal Here, an agent's `swarm new`) goes under
            // it, in its group. Any other goes under the selected session only outside a group,
            // so a group gains only sessions made from one of its own.
            let origin = fresh.lazy.compactMap { self.startedFrom[$0.id] }.first
            let anchor = origin ?? selected?().flatMap { marks.groups[$0] == nil ? $0 : nil }
            for s in fresh { startedFrom[s.id] = nil }
            if let anchor, let i = marks.order.firstIndex(of: anchor) {
                at = i + 1
                if let origin, let group = marks.groups[origin] {
                    for s in fresh where marks.groups[s.id] == nil { marks.setGroup(group, for: s.id) }
                }
            } else {
                at = marks.order.firstIndex { !marks.placed.contains($0) } ?? marks.order.count
            }
            marks.order.insert(contentsOf: fresh.map(\.id), at: at)
        }
        let index = Dictionary(marks.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        sessions.sort { (index[$0.id] ?? 0) < (index[$1.id] ?? 0) }
        let live = Set(sessions.map(\.id))
        let answered = Set(hostState.compactMap { if case .ok = $1 { $0 } else { nil } })
        marks.order.removeAll { id in !live.contains(id) && answered.contains(TmuxSession.host(ofID: id)) }
        let kept = marks.seenActivity.filter { live.contains($0.key) || !answered.contains(TmuxSession.host(ofID: $0.key)) }
        if kept.count != marks.seenActivity.count { marks.seenActivity = kept }
    }

    // MARK: - Per session

    var hidden: Set<String> { marks.hidden }
    var tags: [String: SessionTag] { marks.tags }
    func isUnread(_ s: TmuxSession) -> Bool { marks.isUnread(s) }
    func lastActive(_ s: TmuxSession) -> Date { marks.lastActive(s) }
    func setHidden(_ isHidden: Bool, for id: String) { marks.setHidden(isHidden, for: id) }
    func setTag(_ tag: SessionTag?, for id: String) { marks.setTag(tag, for: id) }
    var icons: [String: String] { marks.icons }
    func setIcon(_ icon: String?, for id: String) { marks.setIcon(icon, for: id) }

    // MARK: - Groups

    var groups: [String: String] { marks.groups }
    func setGroup(_ group: String?, for id: String) { marks.setGroup(group, for: id) }

    /// The groups in use, in list order.
    var groupNames: [String] {
        var seen: [String] = []
        for s in sessions { if let g = marks.groups[s.id], !seen.contains(g) { seen.append(g) } }
        return seen
    }

    /// Groups folded shut in the sidebar, on this device.
    var collapsedGroups: Set<String> = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.sessionsCollapsedGroups) ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsedGroups), forKey: DefaultsKey.sessionsCollapsedGroups) }
    }

    func toggleGroup(_ group: String) {
        if collapsedGroups.remove(group) == nil { collapsedGroups.insert(group) }
    }

    func renameGroup(_ old: String, to new: String) {
        let name = StateLog.clean(new)
        guard !name.isEmpty, name != old else { return }
        for (id, g) in marks.groups where g == old { marks.setGroup(name, for: id) }
        if collapsedGroups.remove(old) != nil { collapsedGroups.insert(name) }
    }

    /// Takes every session out of the group; the sessions stay where they are.
    func ungroup(_ group: String) {
        for (id, g) in marks.groups where g == group { marks.setGroup(nil, for: id) }
        collapsedGroups.remove(group)
    }

    /// `opening`: the session just came into view, so what's unread now gets the unread line.
    func markSeen(_ id: String, opening: Bool = false) {
        guard let s = sessions.first(where: { $0.id == id }) else { return }
        marks.markSeen(s, opening: opening)
    }

    // MARK: - Machines

    /// What kind of machine each host is, detected once and remembered.
    private(set) var machines: [String: Machine] = {
        let raw = UserDefaults.standard.dictionary(forKey: DefaultsKey.hostMachines) as? [String: String] ?? [:]
        return raw.compactMapValues(Machine.init(rawValue:))
    }() {
        didSet { UserDefaults.standard.set(machines.mapValues(\.rawValue), forKey: DefaultsKey.hostMachines) }
    }
    @ObservationIgnored private var detecting: Set<String> = []

    private func detectMachine(_ host: Host) {
        guard detecting.insert(host.name).inserted else { return }
        Task {
            defer { detecting.remove(host.name) }
            guard let machine = await Machine.detect(on: host) else { return }
            machines[host.name] = machine
        }
    }

    /// Moves `id` just before `target`, or to the end without one, in a list that may skip rows.
    func move(_ id: String, before target: String?) {
        guard id != target, let from = sessions.firstIndex(where: { $0.id == id }) else { return }
        marks.placed.insert(id)
        let item = sessions.remove(at: from)
        let to = target.flatMap { t in sessions.firstIndex { $0.id == t } } ?? sessions.count
        sessions.insert(item, at: to)
        let shown = sessions.map(\.id)
        marks.order = shown + marks.order.filter { !shown.contains($0) }
        marks.shareOrder()
    }

    // MARK: - Actions

    func kill(_ s: TmuxSession) async throws {
        guard let host = hosts.host(named: s.host) else { return }
        sessions.removeAll { $0.id == s.id }
        _ = try await pool.run(TmuxCommand(s).kill, on: host)
        await refresh()
    }

    func rename(_ s: TmuxSession, to newName: String) async throws {
        guard let host = hosts.host(named: s.host) else { return }
        let clean = Self.sanitize(newName)
        guard !clean.isEmpty, clean != s.name else { return }
        _ = try await pool.run(TmuxCommand(s).rename(to: clean), on: host)
        marks.migrate(s.id, to: TmuxSession.id(host: s.host, socket: s.socket, name: clean), host: s.host)
        await refresh()
    }

    /// Swaps `:`, `.` and spaces for dashes, since tmux reads `:` and `.` as target separators.
    static func sanitize(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"[:. ]"#, with: "-", options: .regularExpression)
    }

    // MARK: - Cache

    private var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "sessions-v2.json")
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode([TmuxSession].self, from: data) else { return }
        sessions = cached
        arrange()
    }

    private func saveCache() {
        let snapshot = sessions
        let url = cacheURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
    }
}

#if DEBUG
extension SessionStore {
    /// Shows made-up sessions as one finished scan, for demo mode.
    func showDemo(_ demo: [TmuxSession]) {
        sessions = demo
        for host in Set(demo.map(\.host)) {
            hostState[host] = .ok(demo.filter { $0.host == host }.count)
            machines[host] = host == "mini" ? .macMini : .macbook
        }
        lastScan = .now
    }
}
#endif

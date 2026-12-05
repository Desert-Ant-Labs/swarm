import Foundation

/// Syncs session marks across devices through an append-only log on each host
/// (~/.cache/swarm/state.log). Appending means concurrent writers can't clobber each other.
@MainActor
final class StateLog {
    struct SharedState: Sendable {
        var seen: [String: Double] = [:]
        var screens: [String: String] = [:]
        var hidden: [String: (Bool, Double)] = [:]
        var tags: [String: (String, Double)] = [:]
        var icons: [String: (String, Double)] = [:]
        var groups: [String: (String, Double)] = [:]
        /// Sessions an agent started with `swarm new`, and the session it ran in.
        var from: [String: (String, Double)] = [:]
        var order: (ids: [String], placed: [String], at: Double)?
        /// The session opened last on any device, with its host, and when.
        var open: (id: String, at: Double)?
        var lines = 0
        /// The part of the file these lines came from, from the scan's `@L` line; nil without a log.
        var read: (cursor: Cursor, from: Int)?

        /// Adds lines read after these, by the same rules `parse` folds lines with: the later wins a tie.
        mutating func fold(_ newer: SharedState) {
            for (id, t) in newer.seen where t >= seen[id] ?? 0 {
                seen[id] = t
                if let screen = newer.screens[id] { screens[id] = screen }
            }
            func latest<V>(_ old: inout [String: (V, Double)], _ new: [String: (V, Double)]) {
                for (id, v) in new where v.1 >= old[id]?.1 ?? 0 { old[id] = v }
            }
            latest(&hidden, newer.hidden)
            latest(&tags, newer.tags)
            latest(&icons, newer.icons)
            latest(&groups, newer.groups)
            from.merge(newer.from) { _, new in new }
            if let o = newer.order, o.at >= order?.at ?? 0 { order = o }
            if let o = newer.open, o.at >= open?.at ?? 0 { open = o }
            lines += newer.lines
            read = newer.read
        }
    }

    /// Where the app has read a host's log to: the file's inode, since folding replaces the file,
    /// and the byte offset of the end of the last full line read.
    struct Cursor: Equatable, Sendable {
        var inode: String
        var end: Int
    }

    /// Each host's log as read so far, folded, and where the next scan reads from.
    private var folded: [String: SharedState] = [:]
    func cursor(for host: String) -> Cursor? { folded[host]?.read?.cursor }

    /// Adds what a scan read of a host's log to what was read before, or starts over when the
    /// scan read it whole. Returns the whole log folded, or nil when nothing new came, since
    /// merging the same lines again changes nothing.
    func absorb(_ chunk: SharedState, host: String) -> SharedState? {
        guard let read = chunk.read else {
            // No log on the host: start over once one appears.
            let had = folded[host] != nil
            folded[host] = nil
            return had ? nil : chunk
        }
        if read.from == 0 {
            folded[host] = chunk
            return chunk
        }
        // Only the end of a log this launch never read from the start: use it, but read it whole next time.
        // No line count, which would fold the file by the wrong number of lines.
        guard folded[host] != nil else {
            var part = chunk
            part.lines = 0
            return part
        }
        guard chunk.lines > 0 else {
            folded[host]?.read = read
            return nil
        }
        folded[host]?.fold(chunk)
        return folded[host]
    }

    private let hosts: HostStore
    private let marks: SessionMarks
    private let pool = ConnectionPool.shared
    var arrange: @MainActor () -> Void = {}

    init(hosts: HostStore, marks: SessionMarks) {
        self.hosts = hosts
        self.marks = marks
    }

    /// The host that keeps the list order: the first configured host, the same on every device.
    static var layoutHost: String? { Host.defaults.first?.name }

    /// The id without its host, since the log is stored on that host.
    nonisolated private static func key(_ id: String) -> String {
        clean(String(id.drop { $0 != "/" }.dropFirst()))
    }

    nonisolated static func seenLine(_ id: String, at t: Double, screen: String) -> String {
        "seen~|~\(key(id))~|~\(Int(t))~|~\(screen)"
    }

    nonisolated static func hideLine(_ id: String, hidden: Bool, at t: Double) -> String {
        "hide~|~\(key(id))~|~\(hidden ? 1 : 0)~|~\(Int(t))"
    }

    nonisolated static func tagLine(_ id: String, tag: SessionTag?, at t: Double) -> String {
        "tag~|~\(key(id))~|~\(tag?.rawValue ?? "")~|~\(Int(t))"
    }

    nonisolated static func iconLine(_ id: String, icon: String?, at t: Double) -> String {
        "icon~|~\(key(id))~|~\(icon ?? "")~|~\(Int(t))"
    }

    nonisolated static func groupLine(_ id: String, group: String?, at t: Double) -> String {
        "group~|~\(key(id))~|~\(clean(group ?? ""))~|~\(Int(t))"
    }

    /// A name safe in a log line: no field separator, tabs or line breaks.
    nonisolated static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "~|~", with: " ")
            .components(separatedBy: .newlines).joined(separator: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// The session opened last, kept with its host on the layout host.
    nonisolated static func openLine(_ id: String, at t: Double) -> String {
        "open~|~\(clean(id))~|~\(Int(t))"
    }

    nonisolated static func orderLine(_ order: [String], placed: Set<String>, at t: Double) -> String {
        "order~|~\(order.joined(separator: "\t"))~|~\(placed.joined(separator: "\t"))~|~\(Int(t))"
    }

    /// Folds a host's `@S` log lines, keeping the latest entry per session.
    nonisolated static func parse(_ out: String, host: String) -> SharedState {
        var shared = SharedState()
        for line in out.split(separator: "\n") where line.hasPrefix("@S~|~") || line.hasPrefix("@L~|~") {
            let f = line.components(separatedBy: "~|~")
            if f[0] == "@L" {
                if f.count >= 4, let end = Int(f[2]), let from = Int(f[3]) {
                    shared.read = (Cursor(inode: f[1], end: end), from)
                }
                continue
            }
            shared.lines += 1
            switch f.count >= 4 ? f[1] : "" {
            case "seen":
                guard let t = Double(f[3]) else { continue }
                let id = "\(host)/\(f[2])"
                if t >= shared.seen[id] ?? 0 {
                    shared.seen[id] = t
                    if f.count >= 5, !f[4].isEmpty { shared.screens[id] = f[4] }
                }
            case "hide":
                guard f.count >= 5, let t = Double(f[4]) else { continue }
                let id = "\(host)/\(f[2])"
                if t >= shared.hidden[id]?.1 ?? 0 { shared.hidden[id] = (f[3] == "1", t) }
            case "tag":
                guard f.count >= 5, let t = Double(f[4]) else { continue }
                let id = "\(host)/\(f[2])"
                if t >= shared.tags[id]?.1 ?? 0 { shared.tags[id] = (f[3], t) }
            case "icon":
                guard f.count >= 5, let t = Double(f[4]) else { continue }
                let id = "\(host)/\(f[2])"
                if t >= shared.icons[id]?.1 ?? 0 { shared.icons[id] = (f[3], t) }
            case "group":
                guard f.count >= 5, let t = Double(f[4]) else { continue }
                let id = "\(host)/\(f[2])"
                if t >= shared.groups[id]?.1 ?? 0 { shared.groups[id] = (f[3], t) }
            case "from":
                guard f.count >= 5, let t = Double(f[4]) else { continue }
                shared.from["\(host)/\(f[2])"] = ("\(host)/\(f[3])", t)
            case "open":
                guard let t = Double(f[3]), t >= shared.open?.at ?? 0 else { continue }
                shared.open = (f[2], t)
            case "order":
                guard f.count >= 5, let t = Double(f[4]), t >= shared.order?.at ?? 0 else { continue }
                func ids(_ s: String) -> [String] { s.split(separator: "\t").map(String.init) }
                shared.order = (ids(f[2]), ids(f[3]), t)
            default: continue
            }
        }
        return shared
    }

    private var sharedOnce: Set<String> = []

    /// How many lines a log holds before it's rewritten folded. Scans read only new lines, but a
    /// launch reads the whole log, and each `order` line holds the whole list.
    static let foldAfter = 500

    /// Merges a host's log into this device's marks. Marks from before syncing are offered
    /// dated 1, so any later change wins; a log over `foldAfter` lines is rewritten folded.
    func merge(_ remote: SharedState, host: String) {
        var nextSeen = marks.seenActivity, nextScreens = marks.seenScreenHash
        for (id, t) in remote.seen where t > nextSeen[id] ?? 0 || (t == nextSeen[id] && remote.screens[id] != nil) {
            nextSeen[id] = t
            if let screen = remote.screens[id] { nextScreens[id] = screen }
        }
        if nextSeen != marks.seenActivity { marks.seenActivity = nextSeen }
        if nextScreens != marks.seenScreenHash { marks.seenScreenHash = nextScreens }
        var nextHidden = marks.hidden, nextAt = marks.hiddenAt
        for (id, (isHidden, t)) in remote.hidden where t > nextAt[id] ?? 0 {
            if isHidden { nextHidden.insert(id) } else { nextHidden.remove(id) }
            nextAt[id] = t
        }
        if nextHidden != marks.hidden { marks.hidden = nextHidden }
        if nextAt != marks.hiddenAt { marks.hiddenAt = nextAt }
        var nextTags = marks.tags, nextTagsAt = marks.tagsAt
        for (id, (raw, t)) in remote.tags where t > nextTagsAt[id] ?? 0 {
            nextTags[id] = SessionTag(rawValue: raw)
            nextTagsAt[id] = t
        }
        if nextTags != marks.tags { marks.tags = nextTags }
        if nextTagsAt != marks.tagsAt { marks.tagsAt = nextTagsAt }
        var nextIcons = marks.icons, nextIconsAt = marks.iconsAt
        for (id, (name, t)) in remote.icons where t > nextIconsAt[id] ?? 0 {
            nextIcons[id] = name.isEmpty ? nil : name
            nextIconsAt[id] = t
        }
        if nextIcons != marks.icons { marks.icons = nextIcons }
        if nextIconsAt != marks.iconsAt { marks.iconsAt = nextIconsAt }
        var nextGroups = marks.groups, nextGroupsAt = marks.groupsAt
        for (id, (name, t)) in remote.groups where t > nextGroupsAt[id] ?? 0 {
            nextGroups[id] = name.isEmpty ? nil : name
            nextGroupsAt[id] = t
        }
        if nextGroups != marks.groups { marks.groups = nextGroups }
        if nextGroupsAt != marks.groupsAt { marks.groupsAt = nextGroupsAt }
        if host == Self.layoutHost, let o = remote.open, o.at > marks.openAt {
            marks.openSession = o.id
            marks.openAt = o.at
            marks.openHere = false
            marks.openedElsewhere()
        }
        if let o = remote.order, o.at > marks.orderAt {
            let theirs = Set(o.ids)
            marks.order = o.ids + marks.order.filter { !theirs.contains($0) }
            marks.placed = Set(o.placed)
            marks.orderAt = o.at
            arrange()
        }

        if sharedOnce.insert(host).inserted {
            for id in marks.hidden where id.hasPrefix(host + "/") && marks.hiddenAt[id] == nil && remote.hidden[id] == nil {
                marks.hiddenAt[id] = 1
                share(host, Self.hideLine(id, hidden: true, at: 1))
            }
        }
        if host == Self.layoutHost, remote.order == nil, marks.orderAt == 0, !marks.order.isEmpty, sharedOnce.contains(host) {
            share(host, Self.orderLine(marks.order, placed: marks.placed, at: 1))
        }
        if remote.lines > Self.foldAfter {
            var lines: [String] = []
            for (id, t) in nextSeen where id.hasPrefix(host + "/") {
                lines.append(Self.seenLine(id, at: t, screen: nextScreens[id] ?? ""))
            }
            for (id, t) in nextAt where id.hasPrefix(host + "/") {
                lines.append(Self.hideLine(id, hidden: nextHidden.contains(id), at: t))
            }
            for (id, t) in marks.tagsAt where id.hasPrefix(host + "/") {
                lines.append(Self.tagLine(id, tag: marks.tags[id], at: t))
            }
            for (id, t) in marks.iconsAt where id.hasPrefix(host + "/") {
                lines.append(Self.iconLine(id, icon: marks.icons[id], at: t))
            }
            for (id, t) in marks.groupsAt where id.hasPrefix(host + "/") {
                lines.append(Self.groupLine(id, group: marks.groups[id], at: t))
            }
            if host == Self.layoutHost, marks.orderAt > 0 {
                lines.append(Self.orderLine(marks.order, placed: marks.placed, at: marks.orderAt))
            }
            if host == Self.layoutHost, let open = marks.openSession, marks.openAt > 0 {
                lines.append(Self.openLine(open, at: marks.openAt))
            }
            // Only when folding at least halves it: marks that are never dropped could otherwise
            // fold to more than `foldAfter` lines and rewrite the log on every scan.
            if lines.count * 2 < remote.lines { rewrite(host, lines, replacing: remote.lines) }
        }
    }

    /// Lines waiting to go to each host, sent together a moment later.
    private var outbox: [String: [String]] = [:]
    private var flushing: Task<Void, Never>?

    /// Queues a line for a host; a failed write goes back to the front of the queue.
    func share(_ host: String, _ line: String) {
        outbox[host, default: []].append(line)
        guard flushing == nil else { return }
        flushing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            let batch = self.outbox
            self.outbox = [:]
            self.flushing = nil
            for (name, lines) in batch {
                guard let host = self.hosts.host(named: name) else { continue }
                do {
                    try await self.pool.run(Self.append(lines), on: host)
                } catch {
                    self.outbox[name, default: []].insert(contentsOf: lines, at: 0)
                }
            }
        }
    }

    /// Replaces the first `count` lines, the ones folded, and keeps any another device
    /// appended since they were read.
    private func rewrite(_ name: String, _ lines: [String], replacing count: Int) {
        guard let host = hosts.host(named: name) else { return }
        let command = Self.rewrite(lines, replacing: count)
        Task { try? await pool.run(command, on: host) }
    }

    /// Appends lines to the host's log. Not retried once sent: a line written twice would count
    /// twice toward folding.
    nonisolated static func append(_ lines: [String]) -> RemoteCommand<Void> {
        let quoted = lines.map(shellQuoted).joined(separator: " ")
        return RemoteCommand(.line("umask 077; mkdir -p ~/.cache/swarm && chmod 700 ~/.cache/swarm && printf '%s\\n' \(quoted) >> \(path)"),
                             timeout: RemoteTimeout.short, retry: .unsent)
    }

    /// Writes the folded lines in place of the first `count`. Not retried: a second run would
    /// replace lines it never read.
    nonisolated static func rewrite(_ lines: [String], replacing count: Int) -> RemoteCommand<Void> {
        let b64 = Data((lines.joined(separator: "\n") + "\n").utf8).base64EncodedString()
        return RemoteCommand(.line("mkdir -p ~/.cache/swarm && { echo \(b64) | base64 -d; tail -n +\(count + 1) \(path); } > \(path).new && mv \(path).new \(path)"),
                             timeout: RemoteTimeout.short, retry: .unsent)
    }

    nonisolated private static let path = "~/.cache/swarm/state.log"
}

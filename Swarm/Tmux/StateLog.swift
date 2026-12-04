import Foundation

/// Syncs session marks across devices through an append-only log on each host
/// (~/.cache/swarm/state.log). Appending means concurrent writers can't clobber each other.
@MainActor
final class StateLog {
    struct SharedState {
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
        for line in out.split(separator: "\n") where line.hasPrefix("@S~|~") {
            let f = line.components(separatedBy: "~|~")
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

    /// Merges a host's log into this device's marks. Marks from before syncing are offered
    /// dated 1, so any later change wins; a log over 2000 lines is rewritten folded.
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
        if remote.lines > 2000 {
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
            rewrite(host, lines, replacing: remote.lines)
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
                let cmd = "umask 077; mkdir -p ~/.cache/swarm && chmod 700 ~/.cache/swarm && printf '%s\\n' \(lines.map(shellQuoted).joined(separator: " ")) >> ~/.cache/swarm/state.log"
                do {
                    _ = try await self.pool.run(cmd, on: host, timeout: 10)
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
        let body = lines.joined(separator: "\n") + "\n"
        let b64 = Data(body.utf8).base64EncodedString()
        let log = "~/.cache/swarm/state.log"
        let cmd = "mkdir -p ~/.cache/swarm && { echo \(b64) | base64 -d; tail -n +\(count + 1) \(log); } > \(log).new && mv \(log).new \(log)"
        Task { _ = try? await pool.run(cmd, on: host, timeout: 10) }
    }
}

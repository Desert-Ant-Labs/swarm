import Foundation
import Observation

/// Per-session marks kept in UserDefaults by session id: list order, read, hidden and tags.
/// Each change goes out through `share` so `StateLog` can sync it to other devices.
@MainActor
@Observable
final class SessionMarks {
    @ObservationIgnored var share: @MainActor (_ host: String, _ line: String) -> Void = { _, _ in }

    /// The list order by session id. New sessions go on top; activity never moves a row,
    /// since tmux counts merely opening a session as activity.
    var order: [String] = UserDefaults.standard.stringArray(forKey: DefaultsKey.sessionsOrder) ?? [] {
        didSet { UserDefaults.standard.set(order, forKey: DefaultsKey.sessionsOrder) }
    }

    /// Sessions placed by dragging; new sessions go below them.
    var placed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.sessionsPlaced) ?? []) {
        didSet { UserDefaults.standard.set(Array(placed), forKey: DefaultsKey.sessionsPlaced) }
    }

    var orderAt: Double = UserDefaults.standard.double(forKey: DefaultsKey.sessionsOrderAt) {
        didSet { UserDefaults.standard.set(orderAt, forKey: DefaultsKey.sessionsOrderAt) }
    }

    func shareOrder() {
        guard let home = StateLog.layoutHost else { return }
        let now = Date.now.timeIntervalSince1970
        orderAt = now
        share(home, StateLog.orderLine(order, placed: placed, at: now))
    }

    /// The tmux activity time when each session was last open.
    var seenActivity: [String: Double] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsSeen) as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(seenActivity, forKey: DefaultsKey.sessionsSeen) }
    }

    /// The screen hash when each session was last open. tmux counts a redraw as
    /// activity, so activity alone would call an unchanged session new.
    var seenScreenHash: [String: String] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsSeenScreen) as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(seenScreenHash, forKey: DefaultsKey.sessionsSeenScreen) }
    }

    /// Each session's screen hash and when it last changed, as `hash|time`.
    var screenMarks: [String: String] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsScreenMarks) as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(screenMarks, forKey: DefaultsKey.sessionsScreenMarks) }
    }

    /// When tmux created each session, kept a while after it ends: a session with a known name
    /// but a new creation time is a new session, not the old one back.
    var born: [String: Double] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsBorn) as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(born, forKey: DefaultsKey.sessionsBorn) }
    }

    /// Records when a host's sessions were created, and forgets the marks of any that is new
    /// under an old name. Returns those, for the app to forget what it keeps of them.
    func noteBirths(_ found: [TmuxSession], host: String) -> [String] {
        var next = born
        var reborn: [String] = []
        for s in found {
            let t = s.created.timeIntervalSince1970
            if let old = next[s.id], old != t { reborn.append(s.id) }
            next[s.id] = t
        }
        // An ended session's time is kept for a month, long enough to catch its name coming back.
        let live = Set(found.map(\.id))
        let monthAgo = Date.now.timeIntervalSince1970 - 30 * 24 * 3600
        next = next.filter { id, t in live.contains(id) || !id.hasPrefix(host + "/") || t > monthAgo }
        if next != born { born = next }
        for id in reborn { forget(id) }
        for s in found where !reborn.contains(s.id) { dropEarlier(s) }
        return reborn
    }

    /// Drops the synced marks set before the session was created, which belong to an earlier
    /// session of that name: what a device that never saw the old one end would still have.
    /// A few seconds' margin covers the device's and the host's clocks differing.
    private func dropEarlier(_ s: TmuxSession) {
        let id = s.id
        let created = s.created.timeIntervalSince1970 - 5
        // A time of 1 or less stands for a mark from before marks had times: its age is unknown.
        func earlier(_ at: [String: Double]) -> Bool { at[id].map { $0 > 1 && $0 < created } ?? false }
        if groups[id] != nil, earlier(groupsAt) { setGroup(nil, for: id) }
        if tags[id] != nil, earlier(tagsAt) { setTag(nil, for: id) }
        if icons[id] != nil, earlier(iconsAt) { setIcon(nil, for: id) }
        if hidden.contains(id), earlier(hiddenAt) { setHidden(false, for: id) }
    }

    /// Drops every mark of a session, sharing the change so other devices drop theirs too.
    private func forget(_ id: String) {
        order.removeAll { $0 == id }
        placed.remove(id)
        if groups[id] != nil { setGroup(nil, for: id) }
        if tags[id] != nil { setTag(nil, for: id) }
        if icons[id] != nil { setIcon(nil, for: id) }
        if hidden.contains(id) { setHidden(false, for: id) }
        seenActivity[id] = nil
        seenScreenHash[id] = nil
        screenMarks[id] = nil
        readUpTo[id] = nil
    }

    /// Marks sessions seen for the first time as read.
    func meet(_ found: [TmuxSession]) {
        let unmet = found.filter { seenActivity[$0.id] == nil }
        guard !unmet.isEmpty else { return }
        var next = seenActivity
        var screens = seenScreenHash
        for s in unmet {
            next[s.id] = s.activity.timeIntervalSince1970
            screens[s.id] = HostScan.screenHash(s)
        }
        seenActivity = next
        seenScreenHash = screens
    }

    /// Records screen changes for a host's sessions and drops marks of sessions that are gone.
    func noteScreens(_ found: [TmuxSession], host: String) {
        let live = Set(found.map(\.id))
        var marks = screenMarks.filter { !$0.key.hasPrefix(host + "/") || live.contains($0.key) }
        for s in found {
            let hash = HostScan.screenHash(s)
            let old = marks[s.id]?.split(separator: "|")
            if old?.first.map(String.init) != hash {
                marks[s.id] = "\(hash)|\(s.activity.timeIntervalSince1970)"
            }
        }
        if marks != screenMarks { screenMarks = marks }
    }

    /// The last real activity: the agent's last message, else the last screen change.
    func lastActive(_ s: TmuxSession) -> Date {
        if let last = s.run?.lastMessage { return last }
        if let mark = screenMarks[s.id], let t = mark.split(separator: "|").last.flatMap({ Double($0) }) {
            return Date(timeIntervalSince1970: t)
        }
        return s.activity
    }

    /// The session opened last on any device, when, and whether it was on this one.
    var openSession: String? = UserDefaults.standard.string(forKey: DefaultsKey.sessionsOpen) {
        didSet { UserDefaults.standard.set(openSession, forKey: DefaultsKey.sessionsOpen) }
    }
    var openAt: Double = UserDefaults.standard.double(forKey: DefaultsKey.sessionsOpenAt) {
        didSet { UserDefaults.standard.set(openAt, forKey: DefaultsKey.sessionsOpenAt) }
    }
    var openHere: Bool = UserDefaults.standard.bool(forKey: DefaultsKey.sessionsOpenHere) {
        didSet { UserDefaults.standard.set(openHere, forKey: DefaultsKey.sessionsOpenHere) }
    }
    /// Called when another device opened a session after this one did.
    @ObservationIgnored var openedElsewhere: @MainActor () -> Void = {}

    /// A session opened here, shared with the other devices.
    func shareOpen(_ id: String) {
        guard let home = StateLog.layoutHost, id != openSession || !openHere else { return }
        let now = Date.now.timeIntervalSince1970
        openSession = id
        openAt = now
        openHere = true
        share(home, StateLog.openLine(id, at: now))
    }

    /// Where each unread session was read up to when it was opened, for the unread line in
    /// its conversation, until it's left. Not saved: the line is for this visit.
    var readUpTo: [String: Double] = [:]

    /// Marks a session read and shares the change. Opening it keeps where it was read up to, for
    /// the unread line; messages arriving while it's open are read as they come and get no line.
    func markSeen(_ s: TmuxSession, opening: Bool = false) {
        let id = s.id
        let t = s.activity.timeIntervalSince1970
        let screen = HostScan.screenHash(s)
        if opening, readUpTo[id] == nil, isUnread(s), let before = seenActivity[id] { readUpTo[id] = before }
        if (seenActivity[id] ?? 0) < t || seenScreenHash[id] != screen {
            seenActivity[id] = max(seenActivity[id] ?? 0, t)
            seenScreenHash[id] = screen
            share(s.host, StateLog.seenLine(id, at: seenActivity[id] ?? t, screen: screen))
        }
    }

    /// Whether the session has new activity and a changed screen since it was last open.
    func isUnread(_ s: TmuxSession) -> Bool {
        #if DEBUG
        if DebugFlag.allUnread.isSet { return true }
        #endif
        guard let t = seenActivity[s.id], s.activity.timeIntervalSince1970 > t + 1 else { return false }
        guard let screen = seenScreenHash[s.id] else { return true }
        return HostScan.screenHash(s) != screen
    }

    /// Sessions hidden from the list. They keep running.
    var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.sessionsHidden) ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: DefaultsKey.sessionsHidden) }
    }

    /// When each session was last hidden or shown, on any device; the latest wins.
    var hiddenAt: [String: Double] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsHiddenAt) as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(hiddenAt, forKey: DefaultsKey.sessionsHiddenAt) }
    }

    func setHidden(_ isHidden: Bool, for id: String) {
        if isHidden { hidden.insert(id) } else { hidden.remove(id) }
        let now = Date.now.timeIntervalSince1970
        hiddenAt[id] = now
        share(TmuxSession.host(ofID: id), StateLog.hideLine(id, hidden: isHidden, at: now))
    }

    var tags: [String: SessionTag] = {
        let raw = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsTags) as? [String: String] ?? [:]
        return raw.compactMapValues(SessionTag.init(rawValue:))
    }() {
        didSet { UserDefaults.standard.set(tags.mapValues(\.rawValue), forKey: DefaultsKey.sessionsTags) }
    }

    /// When each tag was last set, on any device; the latest wins.
    var tagsAt: [String: Double] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsTagsAt) as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(tagsAt, forKey: DefaultsKey.sessionsTagsAt) }
    }

    func setTag(_ tag: SessionTag?, for id: String) {
        tags[id] = tag
        let now = Date.now.timeIntervalSince1970
        tagsAt[id] = now
        share(TmuxSession.host(ofID: id), StateLog.tagLine(id, tag: tag, at: now))
    }

    /// Each session's SF Symbol, chosen by name.
    var icons: [String: String] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsIcons) as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(icons, forKey: DefaultsKey.sessionsIcons) }
    }

    /// When each icon was last set, on any device; the latest wins.
    var iconsAt: [String: Double] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsIconsAt) as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(iconsAt, forKey: DefaultsKey.sessionsIconsAt) }
    }

    func setIcon(_ icon: String?, for id: String) {
        icons[id] = icon
        let now = Date.now.timeIntervalSince1970
        iconsAt[id] = now
        share(TmuxSession.host(ofID: id), StateLog.iconLine(id, icon: icon, at: now))
    }

    /// The group (sidebar folder) each session is in, by name.
    var groups: [String: String] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsGroups) as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(groups, forKey: DefaultsKey.sessionsGroups) }
    }

    /// When each session's group was last set, on any device; the latest wins.
    var groupsAt: [String: Double] = UserDefaults.standard.dictionary(forKey: DefaultsKey.sessionsGroupsAt) as? [String: Double] ?? [:] {
        didSet { UserDefaults.standard.set(groupsAt, forKey: DefaultsKey.sessionsGroupsAt) }
    }

    func setGroup(_ group: String?, for id: String) {
        let name = group.map(StateLog.clean).flatMap { $0.isEmpty ? nil : $0 }
        guard groups[id] != name else { return }
        groups[id] = name
        let now = Date.now.timeIntervalSince1970
        groupsAt[id] = now
        share(TmuxSession.host(ofID: id), StateLog.groupLine(id, group: name, at: now))
    }

    /// Moves every mark from a renamed session's old id to its new one, and shares them.
    func migrate(_ old: String, to new: String, host: String) {
        func move<V>(_ d: inout [String: V]) {
            if let v = d.removeValue(forKey: old) { d[new] = v }
        }
        order = order.map { $0 == old ? new : $0 }
        if placed.remove(old) != nil { placed.insert(new) }
        if hidden.remove(old) != nil { hidden.insert(new) }
        move(&tags)
        move(&tagsAt)
        move(&icons)
        move(&iconsAt)
        move(&groups)
        move(&groupsAt)
        move(&hiddenAt)
        move(&seenActivity)
        move(&seenScreenHash)
        move(&screenMarks)
        move(&born)

        let now = Date.now.timeIntervalSince1970
        if let t = seenActivity[new] {
            share(host, StateLog.seenLine(new, at: t, screen: seenScreenHash[new] ?? ""))
        }
        if hiddenAt[new] != nil || hidden.contains(new) {
            hiddenAt[new] = now
            share(host, StateLog.hideLine(new, hidden: hidden.contains(new), at: now))
        }
        if tagsAt[new] != nil || tags[new] != nil {
            tagsAt[new] = now
            share(host, StateLog.tagLine(new, tag: tags[new], at: now))
        }
        if iconsAt[new] != nil || icons[new] != nil {
            iconsAt[new] = now
            share(host, StateLog.iconLine(new, icon: icons[new], at: now))
        }
        if groupsAt[new] != nil || groups[new] != nil {
            groupsAt[new] = now
            share(host, StateLog.groupLine(new, group: groups[new], at: now))
        }
        if order.contains(new) { shareOrder() }
    }
}

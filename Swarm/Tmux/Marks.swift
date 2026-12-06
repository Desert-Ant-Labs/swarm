import Foundation

/// A mark with the time it was set, on whichever device set it. Devices sync marks through
/// each host's state log, and on a conflict the later time wins. A time of 0 means never set;
/// a time of 1 stands for a mark from before marks had times, so any real change beats it.
struct Stamped<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value
    var at: Double

    init(_ value: Value, at: Double = 0) {
        self.value = value
        self.at = at
    }

    var isSet: Bool { at > 0 }

    /// Takes `other` when it was set later; with `tiesWin`, also when set at the same time, as
    /// a later line of one log does over an earlier one.
    mutating func adopt(_ other: Stamped, tiesWin: Bool) {
        guard other.isSet, other.at > at || (tiesWin && other.at == at) else { return }
        self = other
    }
}

/// Everything the app keeps about one session, by its id in `SessionMarks`.
struct Marks: Codable, Equatable, Sendable {
    // Synced across devices, the later change winning.
    var hidden = Stamped(false)
    var tag = Stamped<SessionTag?>(nil)
    /// An SF Symbol's name.
    var icon = Stamped<String?>(nil)
    /// The sidebar group the session is in, by name.
    var group = Stamped<String?>(nil)
    /// Marked unread from a message on: where it was read up to then, as a transcript time. The
    /// session stays unread until it's opened again, which shows the unread line from there.
    var unread = Stamped<Double?>(nil)

    /// The tmux activity time when the session was last open, synced: the later one wins.
    var seen: Double?
    /// The screen hash then. tmux counts a redraw as activity, so activity alone would call an
    /// unchanged session new.
    var seenScreen: String?

    // This device only.
    /// The screen hash the last scan saw, and when it last changed: the session's last real
    /// activity when its agent reports none.
    var screen: ScreenChange?
    /// When tmux created the session. Kept a while after it ends: a session with a known name
    /// but a new creation time is a new session, not the old one back.
    var born: Double?

    struct ScreenChange: Codable, Equatable, Sendable {
        var hash: String
        var at: Double
    }

    var isEmpty: Bool { self == Marks() }

    /// Whether the session, whose marks these are, has new activity and a changed screen since
    /// it was last open.
    func isUnread(_ s: TmuxSession) -> Bool {
        #if DEBUG
        if DebugFlag.allUnread.isSet { return true }
        #endif
        if unread.value != nil { return true }
        guard let t = seen, s.activity.timeIntervalSince1970 > t + 1 else { return false }
        guard let seenScreen else { return true }
        return s.screenHash != seenScreen
    }

    /// The session's last real activity: its agent's last message, else its last screen change.
    func lastActive(_ s: TmuxSession) -> Date {
        if let last = s.run?.lastMessage { return last }
        if let t = screen?.at { return Date(timeIntervalSince1970: t) }
        return s.activity
    }

    /// Takes the synced marks that `other` set later: those another device logged, or a later
    /// part of a log. A read mark at the same time wins when it brings its screen.
    mutating func adopt(synced other: Marks, tiesWin: Bool) {
        let mine = seen ?? 0
        if let t = other.seen, t > mine || (t == mine && (tiesWin || other.seenScreen != nil)) {
            seen = t
            if let screen = other.seenScreen { seenScreen = screen }
        }
        hidden.adopt(other.hidden, tiesWin: tiesWin)
        tag.adopt(other.tag, tiesWin: tiesWin)
        icon.adopt(other.icon, tiesWin: tiesWin)
        group.adopt(other.group, tiesWin: tiesWin)
        unread.adopt(other.unread, tiesWin: tiesWin)
    }

    // Decoded field by field with defaults, so a field added later doesn't make every saved mark
    // unreadable, and one a newer build wrote doesn't either.
    enum CodingKeys: String, CodingKey { case hidden, tag, icon, group, unread, seen, seenScreen, screen, born }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hidden = (try? c.decodeIfPresent(Stamped<Bool>.self, forKey: .hidden)) ?? Stamped(false)
        tag = (try? c.decodeIfPresent(Stamped<SessionTag?>.self, forKey: .tag)) ?? Stamped(nil)
        icon = (try? c.decodeIfPresent(Stamped<String?>.self, forKey: .icon)) ?? Stamped(nil)
        group = (try? c.decodeIfPresent(Stamped<String?>.self, forKey: .group)) ?? Stamped(nil)
        unread = (try? c.decodeIfPresent(Stamped<Double?>.self, forKey: .unread)) ?? Stamped(nil)
        seen = try? c.decodeIfPresent(Double.self, forKey: .seen)
        seenScreen = try? c.decodeIfPresent(String.self, forKey: .seenScreen)
        screen = try? c.decodeIfPresent(ScreenChange.self, forKey: .screen)
        born = try? c.decodeIfPresent(Double.self, forKey: .born)
    }
}

extension SessionTag: Codable {}

/// What `SessionMarks` saves: every session's marks, the list order and the session opened
/// last, as one value under one key, written once per batch of changes.
struct SavedMarks: Codable, Equatable, Sendable {
    var sessions: [String: Marks] = [:]
    /// The list order by session id.
    var order: [String] = []
    /// Sessions placed by dragging; new sessions go below them.
    var placed: [String] = []
    /// When the order was last set, on any device.
    var orderAt: Double = 0
    /// The session opened last on any device, and when.
    var open = Stamped<String?>(nil)
    /// Whether that was on this device.
    var openHere = false

    enum CodingKeys: String, CodingKey { case sessions, order, placed, orderAt, open, openHere }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessions = (try? c.decodeIfPresent([String: Marks].self, forKey: .sessions)) ?? [:]
        order = (try? c.decodeIfPresent([String].self, forKey: .order)) ?? []
        placed = (try? c.decodeIfPresent([String].self, forKey: .placed)) ?? []
        orderAt = (try? c.decodeIfPresent(Double.self, forKey: .orderAt)) ?? 0
        open = (try? c.decodeIfPresent(Stamped<String?>.self, forKey: .open)) ?? Stamped(nil)
        openHere = (try? c.decodeIfPresent(Bool.self, forKey: .openHere)) ?? false
    }

    /// The marks as UserDefaults held them before they were one value: a dozen keys, a
    /// dictionary or list each. Read once, the first launch after the move; the old keys stay
    /// for one release so a downgrade still finds them, then go.
    static func legacy(in defaults: UserDefaults) -> SavedMarks? {
        let keys = DefaultsKey.self
        let known = [keys.sessionsOrder, keys.sessionsSeen, keys.sessionsHidden, keys.sessionsTags, keys.sessionsIcons,
                     keys.sessionsGroups, keys.sessionsBorn, keys.sessionsScreenMarks, keys.sessionsOpen]
        guard known.contains(where: { defaults.object(forKey: $0) != nil }) else { return nil }
        func doubles(_ key: String) -> [String: Double] { defaults.dictionary(forKey: key) as? [String: Double] ?? [:] }
        func strings(_ key: String) -> [String: String] { defaults.dictionary(forKey: key) as? [String: String] ?? [:] }

        var saved = SavedMarks()
        saved.order = defaults.stringArray(forKey: keys.sessionsOrder) ?? []
        saved.placed = defaults.stringArray(forKey: keys.sessionsPlaced) ?? []
        saved.orderAt = defaults.double(forKey: keys.sessionsOrderAt)
        saved.open = Stamped(defaults.string(forKey: keys.sessionsOpen), at: defaults.double(forKey: keys.sessionsOpenAt))
        saved.openHere = defaults.bool(forKey: keys.sessionsOpenHere)

        func edit(_ id: String, _ change: (inout Marks) -> Void) { change(&saved.sessions[id, default: Marks()]) }
        for (id, t) in doubles(keys.sessionsSeen) { edit(id) { $0.seen = t } }
        for (id, hash) in strings(keys.sessionsSeenScreen) { edit(id) { $0.seenScreen = hash } }
        for (id, mark) in strings(keys.sessionsScreenMarks) {
            // "hash|time"
            let parts = mark.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 2, let t = Double(parts[1]) else { continue }
            edit(id) { $0.screen = Marks.ScreenChange(hash: String(parts[0]), at: t) }
        }
        for (id, t) in doubles(keys.sessionsBorn) { edit(id) { $0.born = t } }
        // A mark without a time came from before marks had times: 0 keeps it unset for syncing,
        // as the old missing entry did, so the first merge offers it to the host at time 1.
        let hiddenAt = doubles(keys.sessionsHiddenAt)
        for id in defaults.stringArray(forKey: keys.sessionsHidden) ?? [] { edit(id) { $0.hidden = Stamped(true, at: hiddenAt[id] ?? 0) } }
        for (id, t) in hiddenAt { edit(id) { $0.hidden.at = t } }
        let tagsAt = doubles(keys.sessionsTagsAt)
        for (id, raw) in strings(keys.sessionsTags) { edit(id) { $0.tag = Stamped(SessionTag(rawValue: raw), at: tagsAt[id] ?? 0) } }
        for (id, t) in tagsAt { edit(id) { $0.tag.at = t } }
        let iconsAt = doubles(keys.sessionsIconsAt)
        for (id, name) in strings(keys.sessionsIcons) { edit(id) { $0.icon = Stamped(name, at: iconsAt[id] ?? 0) } }
        for (id, t) in iconsAt { edit(id) { $0.icon.at = t } }
        let groupsAt = doubles(keys.sessionsGroupsAt)
        for (id, name) in strings(keys.sessionsGroups) { edit(id) { $0.group = Stamped(name, at: groupsAt[id] ?? 0) } }
        for (id, t) in groupsAt { edit(id) { $0.group.at = t } }
        saved.sessions = saved.sessions.filter { !$0.value.isEmpty }
        return saved
    }
}

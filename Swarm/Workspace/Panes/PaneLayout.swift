import Foundation

/// The workspace's panes: each shows one session, split side by side or stacked, in a tree.
/// One pane is focused: it's the selected session, and the toolbar, menus and shortcuts act on it.
/// A session shows in one pane at most, since its terminal is one view.
struct PaneLayout: Codable, Equatable {
    struct Pane: Codable, Equatable, Identifiable {
        var id = UUID()
        var session: String?
    }

    enum Orientation: String, Codable {
        /// Panes left and right of a vertical divider.
        case sideBySide
        /// Panes above and below a horizontal divider.
        case stacked
    }

    struct Split: Codable, Equatable {
        var id = UUID()
        var orientation: Orientation
        /// The first pane's share of the room.
        var fraction: Double
        var first: Node
        var second: Node
    }

    indirect enum Node: Codable, Equatable {
        case pane(Pane)
        case split(Split)
    }

    /// The most panes a window holds: past four, each is too small to work in.
    static let maxPanes = 4

    private(set) var root: Node
    private(set) var focused: UUID

    init(session: String? = nil) {
        let pane = Pane(session: session)
        root = .pane(pane)
        focused = pane.id
    }

    // MARK: Reading

    /// Every pane, left to right and top to bottom.
    var panes: [Pane] { root.panes }
    var isSplit: Bool { if case .split = root { true } else { false } }
    var canSplit: Bool { panes.count < Self.maxPanes }

    /// Whether a split showing `session` stays within the limit: moving one already on screen keeps the count.
    func canSplit(showing session: String?) -> Bool {
        canSplit || session.flatMap { pane(showing: $0) } != nil
    }
    var focusedPane: Pane? { panes.first { $0.id == focused } }
    /// The sessions on screen, in pane order.
    var sessions: [String] { panes.compactMap(\.session) }

    func pane(showing session: String) -> Pane? { panes.first { $0.session == session } }

    // MARK: Changing

    /// The focused pane's session. Showing a session another pane has focuses that pane instead.
    var focusedSession: String? {
        get { focusedPane?.session }
        set {
            if let newValue, let other = pane(showing: newValue) {
                focused = other.id
            } else {
                update(focused) { $0.session = newValue }
            }
        }
    }

    /// Shows `session` in `pane` and focuses it. Moved from another pane, that pane closes.
    mutating func show(_ session: String, in pane: UUID) {
        guard panes.contains(where: { $0.id == pane }) else { return }
        if let other = self.pane(showing: session) {
            if other.id == pane { focused = pane; return }
            close(other.id)
        }
        update(pane) { $0.session = session }
        focused = pane
    }

    mutating func focus(_ pane: UUID) {
        if panes.contains(where: { $0.id == pane }) { focused = pane }
    }

    /// Focuses the pane `offset` away in reading order, wrapping around.
    mutating func focus(offset: Int) {
        let all = panes
        guard let i = all.firstIndex(where: { $0.id == focused }) else { return }
        focused = all[(i + offset + all.count) % all.count].id
    }

    /// Splits `pane` in two, the new pane after it (or `before`), and focuses the new one. It shows
    /// `session`, or nothing until one is picked. A session already in another pane leaves that pane,
    /// so it isn't shown twice.
    @discardableResult
    mutating func split(_ pane: UUID, _ orientation: Orientation, showing session: String? = nil, before: Bool = false) -> UUID? {
        guard canSplit(showing: session), panes.contains(where: { $0.id == pane }) else { return nil }
        if let session, let other = self.pane(showing: session) {
            if other.id == pane { return nil }
            close(other.id)
        }
        let new = Pane(session: session)
        root = root.replacing(pane) { old in
            .split(Split(orientation: orientation, fraction: 0.5,
                         first: before ? .pane(new) : old, second: before ? old : .pane(new)))
        }
        focused = new.id
        return new.id
    }

    /// Removes a pane and gives its room to its neighbor. The last pane stays and empties instead.
    mutating func close(_ pane: UUID) {
        guard isSplit else {
            update(pane) { $0.session = nil }
            return
        }
        let wasFocused = focused == pane
        let order = panes.map(\.id)
        root = root.removing(pane) ?? root
        if wasFocused, let i = order.firstIndex(of: pane) {
            let remaining = order.filter { $0 != pane }
            focused = remaining[min(max(i - 1, 0), remaining.count - 1)]
        }
    }

    /// A session ended: its pane closes, or empties if it's the only one.
    mutating func remove(session: String) {
        while let pane = pane(showing: session) {
            if isSplit { close(pane.id) } else { update(pane.id) { $0.session = nil }; return }
        }
    }

    /// A session was renamed, which changes its id.
    mutating func rename(session: String, to new: String) {
        guard let pane = pane(showing: session) else { return }
        update(pane.id) { $0.session = new }
    }

    mutating func setFraction(_ fraction: Double, of split: UUID) {
        root = root.updatingSplit(split) { $0.fraction = fraction }
    }

    /// Closes the panes whose session matches, such as shells, which end with the app.
    mutating func closePanes(where matches: (String) -> Bool) {
        for session in sessions where matches(session) { remove(session: session) }
    }

    private mutating func update(_ pane: UUID, _ change: (inout Pane) -> Void) {
        root = root.replacing(pane) { node in
            guard case .pane(var p) = node else { return node }
            change(&p)
            return .pane(p)
        }
    }

    // MARK: Saving

    /// The layout saved last, repaired: focus on a pane that exists, each session in one pane.
    static func saved() -> PaneLayout? {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.paneLayout),
              var layout = try? JSONDecoder().decode(PaneLayout.self, from: data) else { return nil }
        var seen = Set<String>()
        for pane in layout.panes {
            guard let session = pane.session else { continue }
            if !seen.insert(session).inserted { layout.close(pane.id) }
        }
        if layout.focusedPane == nil, let first = layout.panes.first { layout.focused = first.id }
        return layout
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: DefaultsKey.paneLayout)
    }
}

extension PaneLayout.Node {
    var panes: [PaneLayout.Pane] {
        switch self {
        case .pane(let p): [p]
        case .split(let s): s.first.panes + s.second.panes
        }
    }

    /// This tree with the pane `id` swapped for what `change` makes of it.
    func replacing(_ id: UUID, with change: (Self) -> Self) -> Self {
        switch self {
        case .pane(let p): return p.id == id ? change(self) : self
        case .split(var s):
            s.first = s.first.replacing(id, with: change)
            s.second = s.second.replacing(id, with: change)
            return .split(s)
        }
    }

    /// This tree without the pane `id`, its sibling taking its parent's place; nil when it was the whole tree.
    func removing(_ id: UUID) -> Self? {
        switch self {
        case .pane(let p): return p.id == id ? nil : self
        case .split(var s):
            guard let first = s.first.removing(id) else { return s.second }
            guard let second = s.second.removing(id) else { return s.first }
            s.first = first
            s.second = second
            return .split(s)
        }
    }

    func updatingSplit(_ id: UUID, _ change: (inout PaneLayout.Split) -> Void) -> Self {
        guard case .split(var s) = self else { return self }
        if s.id == id { change(&s) }
        s.first = s.first.updatingSplit(id, change)
        s.second = s.second.updatingSplit(id, change)
        return .split(s)
    }
}

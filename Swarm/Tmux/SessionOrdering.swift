import Foundation

/// The list order worked out from the marks, with nothing stored: `SessionStore` writes back
/// only what changed.
enum SessionOrdering {
    struct Result: Equatable {
        /// The sessions in list order.
        var sessions: [TmuxSession]
        /// The saved order, with new sessions placed and those gone from answering hosts dropped.
        var order: [String]
        /// New sessions to put in the group of the session they were started from.
        var joinGroup: [String: String] = [:]
        /// The new sessions placed, whose `startedFrom` entries are used up.
        var placed: [String] = []
    }

    /// New sessions go under the session they were started from (New Terminal Here, an agent's
    /// `swarm new`), in its group; any other goes on top, below the sessions dragged there.
    /// Sessions gone from hosts that answered leave the order; those of hosts that didn't stay.
    /// The session each was started from, for the sessions started then: an origin recorded
    /// within five minutes of the session's creation, the same on every device whenever it looks.
    static func origins(_ startedFrom: [String: Stamped<String>], of sessions: [TmuxSession]) -> [String: String] {
        var out: [String: String] = [:]
        for s in sessions {
            if let anchor = startedFrom[s.id], abs(anchor.at - s.created.timeIntervalSince1970) < 300 { out[s.id] = anchor.value }
        }
        return out
    }

    static func arrange(_ sessions: [TmuxSession], order saved: [String], dragged: Set<String>, groups: [String: String],
                        startedFrom: [String: String], answered: Set<String>) -> Result {
        var order = saved
        var result = Result(sessions: sessions, order: [])
        let known = Set(order)
        let fresh = sessions.filter { !known.contains($0.id) }.sorted { $0.created > $1.created }
        if !fresh.isEmpty {
            let at: Int
            let origin = fresh.lazy.compactMap { startedFrom[$0.id] }.first
            result.placed = fresh.map(\.id)
            if let origin, let i = order.firstIndex(of: origin) {
                at = i + 1
                if let group = groups[origin] {
                    for s in fresh where groups[s.id] == nil { result.joinGroup[s.id] = group }
                }
            } else {
                at = order.firstIndex { !dragged.contains($0) } ?? order.count
            }
            order.insert(contentsOf: fresh.map(\.id), at: at)
        }
        let index = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        result.sessions = sessions.sorted { (index[$0.id] ?? 0) < (index[$1.id] ?? 0) }
        let live = Set(result.sessions.map(\.id))
        order.removeAll { id in !live.contains(id) && answered.contains(TmuxSession.host(ofID: id)) }
        result.order = order
        return result
    }
}

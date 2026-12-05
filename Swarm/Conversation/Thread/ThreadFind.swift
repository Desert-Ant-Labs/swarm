import SwiftUI

/// Find's state, apart from the view: a keystroke changes only the query, which only the find
/// bar reads, and the matches change once the typing pauses.
@MainActor
@Observable
final class ThreadFind {
    var shown = false
    var query = ""
    /// The text the matches are for, as typed.
    private(set) var word: String?
    /// The blocks that contain it, oldest first.
    private(set) var matches: [String] = [] { didSet { matchSet = Set(matches) } }
    private(set) var matchSet: Set<String> = []
    var index = 0
    /// Reading further back in the transcript for a match.
    private(set) var searchingEarlier = false

    var current: String? { matches.indices.contains(index) ? matches[index] : nil }

    /// Matches for the query, the newest one current.
    func search(in blocks: [ChatBlock]) {
        let q = query.trimmingCharacters(in: .whitespaces)
        word = q.isEmpty ? nil : q
        matches = Self.matches(of: q, in: blocks)
        index = max(matches.count - 1, 0)
    }

    /// Matches again after the blocks changed, keeping the current one.
    func refresh(in blocks: [ChatBlock]) {
        guard let word else { return }
        let was = current
        let found = Self.matches(of: word, in: blocks)
        guard found != matches else { return }
        matches = found
        index = was.flatMap { found.firstIndex(of: $0) } ?? min(index, max(found.count - 1, 0))
    }

    /// Moves the current match by `by`, wrapping at the ends, and returns it.
    func step(_ by: Int) -> String? {
        guard !matches.isEmpty else { return nil }
        index = (index + by + matches.count) % matches.count
        return matches[index]
    }

    /// Reads earlier parts of the transcript until a new match turns up or it reaches the start,
    /// and returns the newest new match.
    func searchEarlier(in conversation: Conversation) async -> String? {
        guard !searchingEarlier else { return nil }
        searchingEarlier = true
        defer { searchingEarlier = false }
        let before = matches.count
        for _ in 0..<12 {
            guard conversation.hasEarlier else { break }
            await conversation.loadEarlier()
            refresh(in: conversation.blocks)
            if matches.count > before { break }
        }
        let found = matches.count - before
        guard found > 0 else { return nil }
        index = found - 1
        return matches[index]
    }

    func close() {
        shown = false
        query = ""
        word = nil
        matches = []
        index = 0
    }

    static func matches(of q: String, in blocks: [ChatBlock]) -> [String] {
        guard !q.isEmpty else { return [] }
        let lower = q.lowercased()
        return blocks.filter { $0.searchText.contains(lower) }.map(\.id)
    }
}

/// The find bar over the thread, a view of its own so typing in it redraws only it.
struct ThreadFindOverlay: View {
    @Bindable var find: ThreadFind
    let conversation: Conversation
    let scroll: ThreadScroll

    var body: some View {
        if find.shown {
            FindBar(query: $find.query, count: find.matches.count, current: min(find.index, max(find.matches.count - 1, 0)),
                    canSearchEarlier: conversation.hasEarlier, searchingEarlier: find.searchingEarlier,
                    onStep: { if let id = find.step($0) { jump(to: id) } },
                    onSearchEarlier: { Task { if let id = await find.searchEarlier(in: conversation) { jump(to: id) } } },
                    onClose: { withAnimation(Motion.quick) { find.close() } })
                // Searched once typing pauses, not on every key.
                .task(id: find.query) {
                    guard find.query.trimmingCharacters(in: .whitespaces) != (find.word ?? "") else { return }
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    find.search(in: conversation.blocks)
                    if let id = find.matches.last { jump(to: id) }
                }
                .padding(.top, Space.s)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func jump(to id: String) { scroll.jump(to: id, in: conversation.blocks) }
}

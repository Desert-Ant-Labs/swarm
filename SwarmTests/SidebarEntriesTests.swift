import Foundation
import Testing
@testable import Swarm

/// Shells outside tmux placed among the store's sidebar rows.
struct SidebarEntriesTests {
    private static func session(_ name: String) -> TmuxSession {
        TmuxSession(host: "mini", socket: nil, name: name, windows: 1, attached: false,
                    activity: Date(timeIntervalSince1970: 1), created: Date(timeIntervalSince1970: 1),
                    command: "zsh", path: "~", tail: [])
    }

    private static func shell(_ name: String, after: String? = nil, group: String? = nil) -> AppShell {
        var s = AppShell(host: "mini", name: name, folder: "")
        if after != nil || group != nil { s.place = AppShell.Place(after: after, group: group) }
        return s
    }

    /// a, then group G with b and c, then d.
    private static let items: [SidebarItem] = {
        let a = session("a"), b = session("b"), c = session("c"), d = session("d")
        return [.session(a, group: nil), .group("G", members: [b, c]), .session(b, group: "G"),
                .session(c, group: "G"), .session(d, group: nil)]
    }()

    private static func names(_ list: SidebarEntries) -> [String] {
        list.entries.map { entry in
            switch entry {
            case .shell(let s): s.name
            case .item(.session(let s, _)): s.name
            case .item(.group(let name, _)): "[\(name)]"
            }
        }
    }

    @Test func aShellWithNoPlaceGoesToTheTop() {
        let list = SidebarEntries(items: Self.items, shells: [Self.shell("sh")], collapsed: [])
        #expect(Self.names(list) == ["sh", "a", "[G]", "b", "c", "d"])
        #expect(list.cards["sh"] == nil)
    }

    @Test func aShellSitsUnderTheRowItWasDroppedBelow() {
        let list = SidebarEntries(items: Self.items, shells: [Self.shell("sh", after: "mini//d")], collapsed: [])
        #expect(Self.names(list) == ["a", "[G]", "b", "c", "d", "sh"])
    }

    @Test func aShellInAGroupTakesTheCardsBottom() {
        let sh = Self.shell("sh", after: "mini//c", group: "G")
        let list = SidebarEntries(items: Self.items, shells: [sh], collapsed: [])
        #expect(Self.names(list) == ["a", "[G]", "b", "c", "sh", "d"])
        #expect(list.cards["mini//c"] == .middle)
        #expect(list.cards[sh.id] == .bottom)
    }

    @Test func aShellCanSitUnderAnotherShell() {
        let first = Self.shell("one", after: "mini//a")
        let second = Self.shell("two", after: first.id)
        let list = SidebarEntries(items: Self.items, shells: [second, first], collapsed: [])
        #expect(Self.names(list) == ["a", "one", "two", "[G]", "b", "c", "d"])
    }

    @Test func aShellWhoseRowIsGoneGoesToTheTop() {
        let list = SidebarEntries(items: Self.items, shells: [Self.shell("sh", after: "mini//gone")], collapsed: [])
        #expect(Self.names(list).first == "sh")
    }

    @Test func aShellInAFoldedGroupIsHidden() {
        let items = Array(Self.items.prefix(2)) + [Self.items[4]]
        let list = SidebarEntries(items: items, shells: [Self.shell("sh", after: "mini//c", group: "G")], collapsed: ["G"])
        #expect(Self.names(list) == ["a", "[G]", "d"])
    }
}

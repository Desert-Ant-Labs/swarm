import Foundation
import Testing
@testable import Swarm

/// The sidebar worked out from the sessions in list order and their marks.
struct SessionSidebarTests {
    private static func session(_ name: String, activity: Double = 100) -> TmuxSession {
        var s = TmuxSession(host: "mini", socket: nil, name: name, windows: 1, attached: false,
                            activity: Date(timeIntervalSince1970: activity), created: Date(timeIntervalSince1970: 1),
                            command: "zsh", path: "~", tail: ["$ "])
        s.screenDigest = HostScan.screenHash(s)
        return s
    }

    private static func id(_ name: String) -> String { "mini//\(name)" }

    private static func build(_ sessions: [TmuxSession], _ marks: [String: Marks], showHidden: Bool = false,
                              collapsed: Set<String> = []) -> Sidebar {
        Sidebar(sessions, marks: marks, showHidden: showHidden, collapsed: collapsed,
                stale: { $0.name == "stale" }, machineSymbol: { $0 == "mini" ? "macmini" : "laptopcomputer" })
    }

    private static func marks(group: String? = nil, hidden: Bool = false, tag: SessionTag? = nil) -> Marks {
        var m = Marks()
        m.group = Stamped(group, at: 1)
        m.hidden = Stamped(hidden, at: 1)
        m.tag = Stamped(tag, at: 1)
        return m
    }

    @Test func listsSessionsInOrderWithShortcuts() {
        let sidebar = Self.build(["a", "b", "c"].map { Self.session($0) }, [:])
        #expect(sidebar.order == ["a", "b", "c"].map(Self.id))
        #expect(sidebar.items.map(\.id) == sidebar.order)
        #expect(sidebar.shortcuts[Self.id("a")] == 1)
        #expect(sidebar.shortcuts[Self.id("c")] == 3)
        #expect(sidebar.hasSessions)
    }

    @Test func gathersAGroupUnderItsFirstSession() {
        let sessions = ["a", "g1", "b", "g2"].map { Self.session($0) }
        let marks = [Self.id("g1"): Self.marks(group: "Work"), Self.id("g2"): Self.marks(group: "Work")]
        let sidebar = Self.build(sessions, marks)
        #expect(sidebar.items.map(\.id) == [Self.id("a"), "group:Work", Self.id("g1"), Self.id("g2"), Self.id("b")])
        #expect(sidebar.order == ["a", "g1", "g2", "b"].map(Self.id))
        #expect(sidebar.groupNames == ["Work"])
        #expect(sidebar.rows[Self.id("g1")]?.card == .middle)
        #expect(sidebar.rows[Self.id("g2")]?.card == .bottom)
        #expect(sidebar.rows[Self.id("a")]?.card == nil)
    }

    @Test func aFoldedGroupKeepsItsSessionsInTheOrder() {
        let sessions = ["g1", "g2", "b"].map { Self.session($0) }
        let marks = [Self.id("g1"): Self.marks(group: "Work"), Self.id("g2"): Self.marks(group: "Work")]
        let sidebar = Self.build(sessions, marks, collapsed: ["Work"])
        #expect(sidebar.items.map(\.id) == ["group:Work", Self.id("b")])
        #expect(sidebar.order == ["g1", "g2", "b"].map(Self.id))
        #expect(sidebar.rows[Self.id("g1")] != nil)
    }

    @Test func hiddenSessionsLeaveUnlessShown() {
        let sessions = ["a", "secret"].map { Self.session($0) }
        let marks = [Self.id("secret"): Self.marks(group: "Old", hidden: true)]
        let hidden = Self.build(sessions, marks)
        #expect(hidden.order == [Self.id("a")])
        #expect(hidden.hiddenCount == 1)
        // A hidden session's group still counts among the groups in use.
        #expect(hidden.groupNames == ["Old"])
        let shown = Self.build(sessions, marks, showHidden: true)
        #expect(shown.order.count == 2)
        #expect(shown.rows[Self.id("secret")]?.hidden == true)
    }

    @Test func rowsCarryTheirMarks() {
        var read = Marks()
        read.seen = 50
        read.seenScreen = "other"
        read.tag = Stamped(.blue, at: 2)
        read.icon = Stamped("star", at: 2)
        let sessions = [Self.session("a", activity: 100), Self.session("stale")]
        let sidebar = Self.build(sessions, [Self.id("a"): read])
        let row = sidebar.rows[Self.id("a")]
        #expect(row?.unread == true)
        #expect(row?.tag == .blue)
        #expect(row?.icon == "star")
        #expect(row?.stale == false)
        #expect(row?.machineSymbol == "macmini")
        #expect(row?.session.tail.isEmpty == true)
        #expect(sidebar.rows[Self.id("stale")]?.stale == true)
        // Never seen: not unread.
        #expect(sidebar.rows[Self.id("stale")]?.unread == false)
    }

    @Test func emptyWithoutSessions() {
        let sidebar = Self.build([], [:])
        #expect(!sidebar.hasSessions)
        #expect(sidebar.items.isEmpty)
    }
}

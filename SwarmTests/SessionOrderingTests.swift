import Foundation
import Testing
@testable import Swarm

/// The list order, worked out from the saved order, drags, groups and where sessions came from.
struct SessionOrderingTests {
    private static func session(_ name: String, host: String = "mini", created: Double = 0) -> TmuxSession {
        TmuxSession(host: host, socket: nil, name: name, windows: 1, attached: false,
                    activity: Date(timeIntervalSince1970: created), created: Date(timeIntervalSince1970: created),
                    command: "zsh", path: "~", tail: [])
    }

    private static func ids(_ names: String..., host: String = "mini") -> [String] { names.map { "\(host)//\($0)" } }

    @Test func keepsTheSavedOrder() {
        let sessions = [Self.session("a"), Self.session("b"), Self.session("c")]
        let result = SessionOrdering.arrange(sessions, order: Self.ids("c", "a", "b"), dragged: [], groups: [:],
                                             startedFrom: [:], answered: ["mini"])
        #expect(result.sessions.map(\.name) == ["c", "a", "b"])
        #expect(result.order == Self.ids("c", "a", "b"))
        #expect(result.placed.isEmpty)
    }

    @Test func newSessionsGoOnTopNewestFirst() {
        let sessions = [Self.session("a"), Self.session("new1", created: 10), Self.session("new2", created: 20)]
        let result = SessionOrdering.arrange(sessions, order: Self.ids("a"), dragged: [], groups: [:],
                                             startedFrom: [:], answered: ["mini"])
        #expect(result.sessions.map(\.name) == ["new2", "new1", "a"])
        #expect(Set(result.placed) == Set(Self.ids("new1", "new2")))
    }

    @Test func newSessionsGoBelowDraggedOnes() {
        let sessions = [Self.session("pinned"), Self.session("a"), Self.session("new", created: 5)]
        let result = SessionOrdering.arrange(sessions, order: Self.ids("pinned", "a"), dragged: Set(Self.ids("pinned")),
                                             groups: [:], startedFrom: [:], answered: ["mini"])
        #expect(result.sessions.map(\.name) == ["pinned", "new", "a"])
    }

    @Test func aStartedSessionGoesUnderItsOriginAndJoinsItsGroup() {
        let sessions = [Self.session("a"), Self.session("origin"), Self.session("b"), Self.session("child", created: 9)]
        let origin = Self.ids("origin")[0], child = Self.ids("child")[0]
        let result = SessionOrdering.arrange(sessions, order: Self.ids("a", "origin", "b"), dragged: [],
                                             groups: [origin: "Work"], startedFrom: [child: origin], answered: ["mini"])
        #expect(result.sessions.map(\.name) == ["a", "origin", "child", "b"])
        #expect(result.joinGroup == [child: "Work"])
        #expect(result.placed == [child])
    }

    @Test func dropsGoneSessionsOnlyFromHostsThatAnswered() {
        let sessions = [Self.session("a")]
        let saved = Self.ids("gone") + Self.ids("a") + Self.ids("away", host: "studio")
        let result = SessionOrdering.arrange(sessions, order: saved, dragged: [], groups: [:],
                                             startedFrom: [:], answered: ["mini"])
        #expect(result.order == Self.ids("a") + Self.ids("away", host: "studio"))
        #expect(result.sessions.map(\.name) == ["a"])
    }
}

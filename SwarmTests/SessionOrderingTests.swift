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

    /// An origin counts for the session started then, whenever a device first sees it, and not
    /// for an earlier session of the same name.
    @Test func anOriginCountsByTheSessionsCreationTime() {
        let child = Self.ids("child")[0], origin = Self.ids("origin")[0]
        let anchors = [child: Stamped(origin, at: 1_000)]
        #expect(SessionOrdering.origins(anchors, of: [Self.session("child", created: 1_010)]) == [child: origin])
        #expect(SessionOrdering.origins(anchors, of: [Self.session("child", created: 90_000)]).isEmpty)
    }

    /// Another device's order leaves out running sessions it didn't know, so they're placed as
    /// new, and keeps the ones not running.
    @MainActor
    @Test func adoptingAnOrderPlacesUnknownRunningSessionsAsNew() {
        let name = "swarm.tests.order.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let marks = SessionMarks(defaults: defaults)
        marks.order = Self.ids("new", "a", "b", "away")
        let taken = marks.adoptOrder(StateLog.Order(ids: Self.ids("b", "a"), placed: [], at: 50),
                                     live: Set(Self.ids("new", "a", "b")))
        #expect(taken)
        #expect(marks.order == Self.ids("b", "a", "away"))
        let result = SessionOrdering.arrange([Self.session("a"), Self.session("b"), Self.session("new", created: 5)],
                                             order: marks.order, dragged: [], groups: [:], startedFrom: [:], answered: ["mini"])
        #expect(result.sessions.map(\.name) == ["new", "b", "a"])
    }
}

import Foundation
import Testing
@testable import Swarm

/// Marks moved from a dozen UserDefaults keys into one saved value, read once on the first launch after.
@MainActor
struct MarksMigrationTests {
    /// A fresh defaults domain per test, so nothing touches the app's own.
    private static func defaults() -> UserDefaults {
        let name = "swarm.tests.marks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private static let web = "mini//web"
    private static let api = "mini//api"
    private static let notes = "studio/work/notes"

    private static func legacy() -> UserDefaults {
        let d = defaults()
        let k = DefaultsKey.self
        d.set([web, api], forKey: k.sessionsOrder)
        d.set([web], forKey: k.sessionsPlaced)
        d.set(1_700_000_500.0, forKey: k.sessionsOrderAt)
        d.set([web: 100.0, api: 200.0], forKey: k.sessionsSeen)
        d.set([web: "abc"], forKey: k.sessionsSeenScreen)
        d.set([web: "def|150.5", api: "broken"], forKey: k.sessionsScreenMarks)
        d.set([web: 50.0], forKey: k.sessionsBorn)
        d.set([web, notes], forKey: k.sessionsHidden)
        d.set([web: 300.0, api: 310.0], forKey: k.sessionsHiddenAt)
        d.set([web: "blue", api: "not-a-color"], forKey: k.sessionsTags)
        d.set([web: 400.0], forKey: k.sessionsTagsAt)
        d.set([api: "globe"], forKey: k.sessionsIcons)
        d.set([api: 500.0, notes: 510.0], forKey: k.sessionsIconsAt)
        d.set([notes: "Research"], forKey: k.sessionsGroups)
        d.set([notes: 600.0], forKey: k.sessionsGroupsAt)
        d.set(web, forKey: k.sessionsOpen)
        d.set(700.0, forKey: k.sessionsOpenAt)
        d.set(true, forKey: k.sessionsOpenHere)
        return d
    }

    @Test func readsEveryOldKey() throws {
        let saved = try #require(SavedMarks.legacy(in: Self.legacy()))
        #expect(saved.order == [Self.web, Self.api])
        #expect(saved.placed == [Self.web])
        #expect(saved.orderAt == 1_700_000_500)
        #expect(saved.open == Stamped(Self.web, at: 700))
        #expect(saved.openHere)

        let web = try #require(saved.sessions[Self.web])
        #expect(web.seen == 100)
        #expect(web.seenScreen == "abc")
        #expect(web.screen == Marks.ScreenChange(hash: "def", at: 150.5))
        #expect(web.born == 50)
        #expect(web.hidden == Stamped(true, at: 300))
        #expect(web.tag == Stamped(.blue, at: 400))

        let api = try #require(saved.sessions[Self.api])
        #expect(api.seen == 200)
        #expect(api.screen == nil)
        // Shown again on some device: the time stays, so the change keeps winning.
        #expect(api.hidden == Stamped(false, at: 310))
        // An unknown tag reads as none, as it did before.
        #expect(api.tag.value == nil)
        #expect(api.icon == Stamped("globe", at: 500))

        let notes = try #require(saved.sessions[Self.notes])
        // Hidden before marks had times: no time, so the first merge offers it dated 1.
        #expect(notes.hidden == Stamped(true, at: 0))
        #expect(notes.icon == Stamped(nil, at: 510))
        #expect(notes.group == Stamped("Research", at: 600))
    }

    @Test func nothingToMoveWithoutOldKeys() {
        #expect(SavedMarks.legacy(in: Self.defaults()) == nil)
    }

    @Test func movesOnceAndKeepsTheOldKeys() throws {
        let d = Self.legacy()
        let marks = SessionMarks(defaults: d)
        #expect(marks.order == [Self.web, Self.api])
        #expect(marks.hidden == [Self.web, Self.notes])
        #expect(marks.tags == [Self.web: .blue])
        #expect(marks.groups == [Self.notes: "Research"])
        #expect(marks.openSession == Self.web)

        // Written under the new key at once, and the old keys left for a downgrade.
        let data = try #require(d.data(forKey: DefaultsKey.sessionsMarks))
        let saved = try JSONDecoder().decode(SavedMarks.self, from: data)
        #expect(saved == marks.saved)
        #expect(d.stringArray(forKey: DefaultsKey.sessionsOrder) == [Self.web, Self.api])

        // Once moved, the old keys are no longer read: a change to them is ignored.
        d.set(["changed"], forKey: DefaultsKey.sessionsOrder)
        #expect(SessionMarks(defaults: d).order == [Self.web, Self.api])
    }

    @Test func savesChangesUnderTheNewKey() async throws {
        let d = Self.defaults()
        let marks = SessionMarks(defaults: d)
        marks.setTag(.green, for: Self.web)
        marks.setGroup("Work", for: Self.web)
        // Saves go out on the next turn, off the main actor.
        for _ in 0..<100 where d.data(forKey: DefaultsKey.sessionsMarks) == nil { try await Task.sleep(for: .milliseconds(10)) }
        var reloaded = SessionMarks(defaults: d)
        for _ in 0..<100 where reloaded.tags[Self.web] == nil {
            try await Task.sleep(for: .milliseconds(10))
            reloaded = SessionMarks(defaults: d)
        }
        #expect(reloaded.tags == [Self.web: .green])
        #expect(reloaded.groups == [Self.web: "Work"])
    }

    @Test func decodesWithMissingAndUnknownFields() throws {
        let json = #"{"sessions":{"mini//web":{"seen":5,"future":true}},"order":["mini//web"],"later":1}"#
        let saved = try JSONDecoder().decode(SavedMarks.self, from: Data(json.utf8))
        #expect(saved.sessions["mini//web"]?.seen == 5)
        #expect(saved.sessions["mini//web"]?.hidden == Stamped(false))
        #expect(saved.order == ["mini//web"])
        #expect(saved.orderAt == 0)
    }

    @Test func stampedAdoptsOnlyLaterChanges() {
        var mark = Stamped(true, at: 10)
        mark.adopt(Stamped(false, at: 5), tiesWin: true)
        #expect(mark == Stamped(true, at: 10))
        mark.adopt(Stamped(false, at: 10), tiesWin: false)
        #expect(mark == Stamped(true, at: 10))
        mark.adopt(Stamped(false, at: 10), tiesWin: true)
        #expect(mark == Stamped(false, at: 10))
        // Never set: nothing to adopt.
        mark.adopt(Stamped(true, at: 0), tiesWin: true)
        #expect(mark == Stamped(false, at: 10))
    }
}

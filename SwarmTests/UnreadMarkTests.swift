import Foundation
import Testing
@testable import Swarm

/// A session marked unread from a message: unread until it's opened again, then the unread line
/// starts at that message.
@MainActor
struct UnreadMarkTests {
    private static func session(activity: Double = 100) -> TmuxSession {
        var s = TmuxSession(host: "mini", socket: nil, name: "web", windows: 1, attached: false,
                            activity: Date(timeIntervalSince1970: activity), created: Date(timeIntervalSince1970: 1),
                            command: "zsh", path: "~", tail: ["$ "])
        s.screenDigest = HostScan.screenHash(s)
        return s
    }

    private static func marks() -> SessionMarks {
        let name = "swarm.tests.unread.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return SessionMarks(defaults: defaults)
    }

    @Test func staysUnreadUntilOpenedAgain() {
        let marks = Self.marks()
        let s = Self.session()
        marks.markSeen(s, opening: true)
        #expect(!marks.isUnread(s))

        var shared: [String] = []
        marks.share = { _, line in shared.append(line) }
        marks.setUnread(40, for: s.id)
        #expect(marks.isUnread(s))
        #expect(marks.readUpTo[s.id] == 40)
        #expect(shared.last == "unread~|~/web~|~40.000~|~\(Int(marks[s.id].unread.at))")

        // Left, or changed while still open: still unread.
        marks.readUpTo[s.id] = nil
        marks.markSeen(Self.session(activity: 200))
        #expect(marks.isUnread(s))

        // Opened again: the line starts where it was marked, and the session is read.
        marks.markSeen(s, opening: true)
        #expect(marks.readUpTo[s.id] == 40)
        #expect(!marks.isUnread(s))
        #expect(shared.last?.hasPrefix("unread~|~/web~|~~|~") == true)
    }

    @Test func anotherDevicesMarkSyncs() {
        let marks = Self.marks()
        let s = Self.session()
        marks.markSeen(s, opening: true)
        let shared = StateLog.parse("@L~|~1~|~10~|~0\n@S~|~unread~|~/web~|~40.000~|~500", host: "mini")
        marks.adopt(shared.sessions)
        #expect(marks.isUnread(s))
        #expect(marks[s.id].unread == Stamped(40, at: 500))
    }
}

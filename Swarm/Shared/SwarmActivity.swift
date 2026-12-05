#if os(iOS)
import ActivityKit
import Foundation

/// The Live Activity: sessions that wait for you or have news, most pressing first, with counts.
struct SwarmActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var waiting: Int
        /// Every working session, with news or not.
        var working: Int
        /// Finished, with something unread.
        var fresh: Int
        var rows: [Row]
        /// Every session with news, of which `rows` are the first few.
        var news: Int
        /// When the content last changed, or the last refresh a few minutes on, shown as a time so an old state reads as old.
        var updated: Date = .now
    }

    struct Row: Codable, Hashable {
        enum Kind: String, Codable { case waiting, working, fresh }
        var kind: Kind
        var name: String
        var detail: String?
    }
}
#endif

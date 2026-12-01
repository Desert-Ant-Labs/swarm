#if os(iOS)
import ActivityKit
import Foundation

/// The Live Activity: sessions that are waiting, working or have news, most pressing first.
struct SwarmActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var waiting: Int
        var working: Int
        /// Finished, with something unread.
        var fresh: Int
        var rows: [Row]
        /// When the app last heard from the hosts, shown relative so an old state reads as old.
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

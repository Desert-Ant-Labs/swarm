import Foundation

/// The last scan's sessions on disk, so the list shows at once on launch.
@MainActor
final class SessionCache {
    private let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appending(path: "sessions-v2.json")
    /// The sessions last read or written, so an unchanged list isn't encoded and written again.
    private var last: [TmuxSession] = []

    func load() -> [TmuxSession]? {
        guard let data = try? Data(contentsOf: url),
              var saved = try? JSONDecoder().decode([TmuxSession].self, from: data) else { return nil }
        // A cache from before screen hashes were kept has none: work them out once here.
        for i in saved.indices where saved[i].screenDigest == nil { saved[i].screenDigest = HostScan.screenHash(saved[i]) }
        last = saved
        return saved
    }

    func save(_ sessions: [TmuxSession]) {
        guard sessions != last else { return }
        last = sessions
        let url = url
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(sessions) { try? data.write(to: url, options: .atomic) }
        }
    }
}

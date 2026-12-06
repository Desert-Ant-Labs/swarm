import Foundation

/// Tells the session's host which session this phone shows, so swarm-push skips "needs you" and
/// "finished" pushes for a session you're looking at. A `FOCUS=<time> <socket/name>` line in this
/// phone's file in ~/.local/state/swarm/push, with the host's own clock: written when the session comes
/// on screen, again every 10 seconds while it stays, and cleared when the app leaves the front.
/// swarm-push trusts it for 20 seconds, so a phone that locks without a word stops counting soon.
@MainActor
final class PushFocus {
    static let shared = PushFocus()

    static let refresh: Duration = .seconds(10)

    private struct Shown: Equatable {
        var host: Host
        var key: String
    }

    private var shown: Shown?
    private var refreshing: Task<Void, Never>?

    /// The session on screen while the app is in front, or nil.
    func show(_ session: TmuxSession?, on host: Host?) {
        let next = session.flatMap { s in host.map { Shown(host: $0, key: "\(s.socket ?? "")/\(s.name)") } }
        guard next != shown else { return }
        let old = shown
        shown = next
        refreshing?.cancel()
        refreshing = nil
        // The new session's line replaces the old one on the same host; another host's is cleared.
        if let old, old.host.name != next?.host.name, let clear = Push.shared.focusCommand(key: nil) {
            Task { try? await ConnectionPool.shared.run(clear, on: old.host) }
        }
        guard let next else { return }
        refreshing = Task {
            while !Task.isCancelled {
                if let write = Push.shared.focusCommand(key: next.key) {
                    try? await ConnectionPool.shared.run(write, on: next.host)
                }
                try? await Task.sleep(for: Self.refresh)
            }
        }
    }
}

extension AppModel {
    /// The focused session, while the app is in front: on a phone the one on screen, on an iPad the
    /// focused pane's.
    func reportFocus() {
        let s = isActive ? selectedID.flatMap { session(id: $0) } : nil
        PushFocus.shared.show(s, on: s.flatMap { hosts.host(named: $0.host) })
    }
}

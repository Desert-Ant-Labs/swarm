import Foundation

/// One connection per host's screen, shared by every view showing it so moving between them is instant.
@MainActor
final class ScreenRegistry {
    private var screens: [String: ScreenSession] = [:]
    private var screenViewers: [String: Int] = [:]

    func screen(for host: Host) -> ScreenSession {
        if let s = screens[host.name] { return s }
        let s = ScreenSession(host: host)
        screens[host.name] = s
        return s
    }

    /// Counts views showing a screen and closes the connection a second after the last one goes,
    /// so moving between panel and full screen keeps it.
    func screenViewer(of host: Host, added: Bool) {
        screenViewers[host.name, default: 0] += added ? 1 : -1
        guard !added, screenViewers[host.name, default: 0] <= 0 else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard screenViewers[host.name, default: 0] <= 0, let s = screens.removeValue(forKey: host.name) else { return }
            screenViewers[host.name] = nil
            s.disconnect()
        }
    }
}

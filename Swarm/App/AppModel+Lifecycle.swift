import SwiftUI

/// Activation and backgrounding: scanning while active, a little background time on iOS,
/// and restoring the layout after the app switcher.
extension AppModel {
    func becameActive() {
        isActive = true
        activeSince = .now
        followOpenSession()
        #if os(iOS)
        endBackgroundTime()
        #endif
        Task { await restoreSelection() }
        sessions.startPolling()
        terminals.resumeAll()
    }

    /// Keeps scanning for the background time iOS grants, then leaves it to background refresh.
    func resignedActive() {
        isActive = false
        #if os(iOS)
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "scan") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
        if backgroundTime == .invalid { sessions.stopPolling() }
        BackgroundRefresh.schedule()
        #else
        sessions.stopPolling()
        #endif
    }

    #if os(iOS)
    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        if !isActive { sessions.stopPolling() }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    /// One scan on a background wake so the Live Activity and alerts catch up.
    func backgroundRefresh() async {
        BackgroundRefresh.schedule()
        await sessions.refresh()
    }
    #endif

    func leavingForeground() {
        if layoutBeforeLeaving == nil { layoutBeforeLeaving = (columns, isSessionDrawerOpen) }
    }

    /// Restores the layout twice, since the split view resettles its own a moment after returning.
    func backInForeground() {
        guard let saved = layoutBeforeLeaving else { return }
        layoutBeforeLeaving = nil
        restore(saved)
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            restore(saved)
        }
    }

    private func restore(_ saved: (columns: NavigationSplitViewVisibility, isSessionDrawerOpen: Bool)) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            if columns != saved.columns { columns = saved.columns }
            if isSessionDrawerOpen != saved.isSessionDrawerOpen { isSessionDrawerOpen = saved.isSessionDrawerOpen }
        }
    }
}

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
        reportFocus()
        #endif
        // A connection can die while the app is away and still look open: check each now
        // rather than when a command times out, and let hosts that failed connect again at once.
        Task {
            await ConnectionPool.shared.resetBackoff()
            await ConnectionPool.shared.verifyAll()
        }
        Task { await restoreSelection() }
        sessions.startPolling()
        if !outOfSight { resumeConversations() }
        terminals.resumeAll()
    }

    /// Keeps scanning for the background time iOS grants, then leaves it to background refresh.
    func resignedActive() {
        isActive = false
        sessions.flushStateLog()
        sessions.marks.flushSave()
        #if os(iOS)
        reportFocus()
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "scan") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
        if backgroundTime == .invalid {
            sessions.stopPolling()
            pauseConversations()
        }
        BackgroundRefresh.schedule()
        #else
        sessions.stopPolling()
        #endif
    }

    // MARK: - Saving power

    /// Follows what decides how much work is worth doing: whether anyone can see the app, and
    /// Low Power Mode.
    func followPower() {
        let center = NotificationCenter.default
        center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setPace() }
        }
        #if os(macOS)
        // Covered by other windows, hidden, on another Space, or the display is off. Another app
        // in front with Swarm still in sight doesn't count.
        center.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sightChanged(NSApp.occlusionState.contains(.visible)) }
        }
        #endif
        setPace()
    }

    private func setPace() {
        sessions.pace = outOfSight || ProcessInfo.processInfo.isLowPowerModeEnabled ? .resting : .watching
    }

    #if os(macOS)
    /// Out of sight, the open conversations stop following and the hosts look less often, which
    /// still brings alerts within seconds. A moment later, so a quick look at another window
    /// doesn't stop and start everything. In sight again, it all catches up at once.
    private func sightChanged(_ visible: Bool) {
        losingSight?.cancel()
        losingSight = nil
        if visible {
            guard outOfSight else { return }
            outOfSight = false
            setPace()
            resumeConversations()
        } else if !outOfSight {
            losingSight = Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled else { return }
                outOfSight = true
                setPace()
                pauseConversations()
            }
        }
    }
    #endif

    #if os(iOS)
    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        let task = backgroundTime
        backgroundTime = .invalid
        guard !isActive else {
            UIApplication.shared.endBackgroundTask(task)
            return
        }
        sessions.stopPolling()
        pauseConversations()
        // Closes each connection before iOS suspends the app, so the host ends its channels.
        // One left open just goes quiet, and the host keeps its `tail -F` running.
        Task {
            _ = try? await withTimeout(2) { await ConnectionPool.shared.closeAll() }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// One scan on a background wake so the Live Activity and alerts catch up. Returns once the
    /// activity shows it: iOS suspends the app when this returns.
    func backgroundRefresh() async {
        BackgroundRefresh.schedule()
        await sessions.refresh()
        await LiveStatus.shared.finishUpdates()
    }
    #endif

}

import ActivityKit
import Foundation
import UIKit
import os

/// Runs the Live Activity: started when a session is working or waiting, updated after
/// each scan, ended when everything is quiet.
@MainActor
final class LiveStatus {
    static let shared = LiveStatus()
    private var activity: Activity<SwarmActivity>?
    private var last: SwarmActivity.ContentState?
    /// Swiped away by the user; stays away until everything is quiet again.
    private var dismissed = false
    private var watcher: Task<Void, Never>?
    /// The activity this build started, kept so a relaunch can adopt it.
    private static let savedKey = DefaultsKey.liveActivity
    /// Bumped when ContentState changes shape, so an older activity is replaced, not read.
    private static let layout = 2

    /// Updates the activity only when its content changes or every few minutes, and starts a
    /// new one only in the foreground, since iOS refuses to start one in the background.
    func update(_ sessions: [TmuxSession], hidden: Set<String>, unread: Set<String>) {
        let log = Logger.live
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { log.error("live activities off"); return }
        let mode = NotifySettings.shared.live
        guard mode != .off else { dismissed = false; end(); return }
        let shown = sessions.filter { !hidden.contains($0.id) }
        let waiting = shown.filter { $0.state == .needsYou }
        let working = mode == .all ? shown.filter { $0.state == .working } : []
        let fresh = mode == .all ? shown.filter { $0.state != .needsYou && $0.state != .working && unread.contains($0.id) } : []
        log.info("scan: \(waiting.count) waiting, \(working.count) working, \(fresh.count) new")
        if waiting.isEmpty && working.isEmpty && fresh.isEmpty {
            dismissed = false
            end()
            return
        }
        guard !dismissed else { return }
        adopt()
        func clean(_ s: String?) -> String? {
            guard let s else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : String(t.prefix(120))
        }
        /// The agent's status line without its timer and token count, which would make every scan an update.
        func now(_ s: TmuxSession) -> String? {
            guard let status = s.screen.status else { return nil }
            let words = status.replacingOccurrences(of: #"\s*\(.*$"#, with: "", options: .regularExpression)
            return clean(words)
        }
        let rows: [SwarmActivity.Row] =
            waiting.map { .init(kind: .waiting, name: $0.name,
                                detail: clean($0.screen.prompt?.question) ?? "Waiting for you") }
            + working.map { .init(kind: .working, name: $0.name,
                                  detail: now($0) ?? clean($0.run?.title) ?? clean($0.informativeHeadline)) }
            + fresh.map { .init(kind: .fresh, name: $0.name, detail: clean($0.informativeHeadline)) }
        var state = SwarmActivity.ContentState(
            waiting: waiting.count, working: working.count, fresh: fresh.count,
            rows: Array(rows.prefix(4)), updated: last?.updated ?? .now)
        let stale = Date.now.timeIntervalSince(state.updated) > 4 * 60
        guard state != last || stale else { return }
        state.updated = .now
        last = state
        let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(30 * 60))
        if let activity {
            Task { await activity.update(content) }
            return
        }
        guard UIApplication.shared.applicationState != .background else {
            last = nil
            return
        }
        for old in Activity<SwarmActivity>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }
        do {
            let started = try Activity.request(attributes: SwarmActivity(), content: content)
            activity = started
            UserDefaults.standard.set("\(started.id) \(Self.layout)", forKey: Self.savedKey)
            watch(started)
            log.info("started: \(state.rows.count) rows")
        } catch {
            last = nil
            log.error("request failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Adopts the activity still showing after a relaunch, if this build started it.
    private func adopt() {
        guard activity == nil,
              let saved = UserDefaults.standard.string(forKey: Self.savedKey),
              let found = Activity<SwarmActivity>.activities.first(where: {
                  saved == "\($0.id) \(Self.layout)" && Self.showing($0.activityState)
              }) else { return }
        activity = found
        last = found.content.state
        watch(found)
    }

    private static func showing(_ state: ActivityState) -> Bool {
        state == .active || state == .stale
    }

    /// Notices when the activity stops (iOS ends it after eight hours, or the user swipes it away).
    /// Going straight from showing to dismissed means a swipe.
    private func watch(_ activity: Activity<SwarmActivity>) {
        watcher?.cancel()
        watcher = Task { [weak self] in
            var previous = activity.activityState
            for await state in activity.activityStateUpdates {
                guard let self, self.activity?.id == activity.id else { return }
                if !Self.showing(state) {
                    if state == .dismissed && Self.showing(previous) { self.dismissed = true }
                    self.activity = nil
                    self.last = nil
                    return
                }
                previous = state
            }
        }
    }

    private func end() {
        last = nil
        watcher?.cancel()
        watcher = nil
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
        let all = Activity<SwarmActivity>.activities
        activity = nil
        for a in all { Task { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}

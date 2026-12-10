import Foundation
import Testing
@testable import Swarm

/// The line under the composer that sums up the background work.
struct ViewConversationTests {
    @Test func countThenFirstLineThatSaysMore() {
        let summary = BackgroundTasksButton.summary(count: 12, footer: ["12 background tasks", "◯ general-purpose   waiting on 9 shells"])
        #expect(summary == "12 in background · general-purpose: waiting on 9 shells")
    }

    @Test func noCountOnlyTheDetail() {
        #expect(BackgroundTasksButton.summary(count: 0, footer: ["● one  two   three"]) == "one: two three")
    }

    @Test func onlyTheCount() {
        #expect(BackgroundTasksButton.summary(count: 1, footer: ["1 background task"]) == "1 in background")
    }

    @Test func nothing() {
        #expect(BackgroundTasksButton.summary(count: 0, footer: []).isEmpty)
    }

    @Test func activityTabsPutPlanFirstAndCombineStatus() {
        #expect(ActivityTab.available(hasPlan: true, hasBackground: true) == [.plan, .status])
        #expect(ActivityTab.available(hasPlan: false, hasBackground: true) == [.status])
        #expect(ActivityTab.available(hasPlan: true, hasBackground: false) == [.plan])
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: true, hasRunning: true, hasDone: true) == .status)
        #expect(ActivityTab.resolved(preferred: .plan, hasPlan: true, hasRunning: true, hasDone: true) == .plan)
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: true, hasRunning: false, hasDone: true) == .plan)
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: false, hasRunning: false, hasDone: true) == .status)
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: false, hasRunning: false, hasDone: false) == nil)
    }

    @Test @MainActor func newSessionAgentsAreAlphabetical() {
        let all = NewSessionView.orderedAgents(installed: nil).map(\.name)
        #expect(all == all.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        let subset = NewSessionView.orderedAgents(installed: ["pi", "claude", "antigravity"]).map(\.name)
        #expect(subset == ["Antigravity", "Claude Code", "Pi"])
        let missingAgy = NewSessionView.orderedAgents(installed: ["claude"]).map(\.name)
        #expect(missingAgy == ["Antigravity", "Claude Code"])
    }

    @Test func launchCommandInstallsAntigravityWhenMissing() {
        let agy = AntigravityPlugin()
        let installing = agy.launchCommand(named: "work", installIfMissing: true)
        #expect(installing.contains("https://antigravity.google/cli/install.sh"))
        #expect(installing.hasSuffix("&& agy"))
        #expect(agy.launchCommand(named: "work", installIfMissing: false) == "agy")
        #expect(ClaudePlugin().launchCommand(named: "work", installIfMissing: true) == "claude -n 'work'")
    }

    @Test @MainActor func newSessionDefaultNameUsesMachineAndAvoidsRunningNames() {
        #expect(NewSessionView.defaultSessionName(for: "mini", running: []) == "mini")
        #expect(NewSessionView.defaultSessionName(for: "mini", running: ["mini"]) == "mini-2")
        #expect(NewSessionView.defaultSessionName(for: "mini", running: ["mini", "mini-2"]) == "mini-3")
        #expect(NewSessionView.defaultSessionName(for: "", running: []) == "")
    }
}

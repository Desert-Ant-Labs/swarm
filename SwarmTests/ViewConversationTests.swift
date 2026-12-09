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

    @Test @MainActor func newSessionAgentsAreAlphabetical() {
        let all = NewSessionView.orderedAgents(installed: nil).map(\.name)
        #expect(all == all.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        let subset = NewSessionView.orderedAgents(installed: ["pi", "claude", "antigravity"]).map(\.name)
        #expect(subset == ["Antigravity", "Claude Code", "Pi"])
    }
}

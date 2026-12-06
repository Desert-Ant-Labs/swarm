import Foundation
import Testing
@testable import SwarmHost

/// `swarm usage`: reading the agents' files, the levels, and the table.
struct UsageTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func readsClaudesLimits() throws {
        let json = #"{"rate_limits":{"seven_day":{"used_percentage":90,"resets_at":1800100000},"five_hour":{"used_percentage":41.6}}}"#
        let claude = try #require(UsageReport.claude(status: Data(json.utf8), reportedAt: 1))
        #expect(claude.windows.map(\.label) == ["5-hour", "Weekly"])
        #expect(claude.windows.map(\.percent) == [42, 90])
        #expect(UsageReport.claude(status: Data(#"{"model":{}}"#.utf8), reportedAt: 1) == nil)
    }

    @Test func readsCodexsRateLimits() throws {
        let line = #"{"timestamp":"2027-01-15T08:00:00.000Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":12.4,"window_minutes":300},"secondary":{"used_percent":55.5,"window_minutes":10080,"resets_at":1800100000}}}}"#
        let codex = try #require(UsageReport.codex(tokenCount: Data(line.utf8), reportedAt: 1))
        #expect(codex.windows.map(\.key) == ["five_hour", "seven_day"])
        #expect(codex.windows.map(\.percent) == [12, 56])
        #expect(codex.reportedAt != 1)
    }

    @Test func levelsMatchTheApp() {
        #expect(UsageReport.Level(percent: 79) == .normal)
        #expect(UsageReport.Level(percent: 80) == .high)
        #expect(UsageReport.Level(percent: 94) == .high)
        #expect(UsageReport.Level(percent: 95) == .critical)
    }

    @Test func colorsOnlyPastEightyPercent() {
        let report = UsageReport(agents: [.init(agent: "Claude", reportedAt: now.timeIntervalSince1970, windows: [
            .init(key: "five_hour", label: "5-hour", percent: 50, resetsAt: nil),
            .init(key: "seven_day", label: "Weekly", percent: 85, resetsAt: nil),
            .init(key: "seven_day_opus", label: "Weekly · Opus", percent: 97, resetsAt: nil),
        ])])
        let lines = report.lines(now: now, color: true)
        #expect(!lines[0].contains("\u{1B}"))
        #expect(lines[1].contains("38;5;214m"))
        #expect(lines[2].contains("38;5;196m"))
        #expect(report.lines(now: now, color: false).allSatisfy { !$0.contains("\u{1B}") })
    }

    @Test func aWindowThatResetHasNoNumber() {
        let report = UsageReport(agents: [.init(agent: "Claude", reportedAt: now.timeIntervalSince1970 - 7200, windows: [
            .init(key: "five_hour", label: "5-hour", percent: 99, resetsAt: now.timeIntervalSince1970 - 60),
        ])])
        let line = report.lines(now: now)[0]
        #expect(!line.contains("99%") && line.contains("nothing reported since") && line.contains("as of 2 h ago"))
    }

    @Test func everyHostNamesTheOnesThatDidntAnswer() {
        let report = UsageReport(agents: [.init(agent: "Claude", reportedAt: nil, windows: [.init(key: "seven_day", label: "Weekly", percent: 90, resetsAt: nil)])])
        let lines = UsageReport.lines(hosts: [("mini", report), ("pi", nil)], now: now)
        #expect(lines == ["mini  Claude  Weekly   90%", "pi: didn't answer"])
    }

    @Test func theCommandParsesAndGoesThroughTheAppAsJSON() throws {
        #expect(try SwarmCommand.parse(["usage"]) == .usage(all: false, host: nil, json: false))
        #expect(try SwarmCommand.parse(["usage", "--all"]) == .usage(all: true, host: nil, json: false))
        #expect(try SwarmCommand.parse(["usage", "--host", "studio", "--json"]) == .usage(all: false, host: "studio", json: true))
        let all = try #require(Request(.usage(all: true, host: nil, json: false)))
        #expect(all.verb == "usage" && all.host == nil && all.args == ["--json"])
        let one = try #require(Request(.usage(all: false, host: "studio", json: false)))
        #expect(one.host == "studio" && one.args == ["--json"])
        #expect(Request(.usage(all: false, host: nil, json: false)) == nil)
    }
}

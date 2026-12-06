import Foundation
import Testing
@testable import SwarmHost

struct UsageAlertTests {
    static let token = String(repeating: "a", count: 64)
    static let now: Double = 1_800_000_000

    static func phone(_ usage: String?) -> Phone {
        var text = "ENV=sandbox\nTOPIC=com.example\nHOST=mini\n"
        if let usage { text += "USAGE=\(usage)\n" }
        return Phone.parse(token: token, text: text)!
    }

    static func report(_ percent: Int, resets: Double? = now + 3600) -> UsageReport {
        UsageReport(agents: [.init(agent: "Claude", reportedAt: now, windows: [
            .init(key: "five_hour", label: "5-hour", percent: percent, resetsAt: resets),
        ])])
    }

    @Test func thresholdComesFromThePhoneFile() {
        #expect(Self.phone("95").usageThreshold == 95)
        #expect(Self.phone(nil).usageThreshold == nil)
        #expect(Self.phone("0").usageThreshold == nil)
        #expect(Self.phone("x").usageThreshold == nil)
    }

    @Test func dueOnceAtOrPastTheShareUntilTheWindowResets() {
        let phone = Self.phone("95")
        #expect(UsageAlert.due(phones: [phone], report: Self.report(94), sent: [], now: Self.now).isEmpty)
        let due = UsageAlert.due(phones: [phone], report: Self.report(95), sent: [], now: Self.now)
        #expect(due.count == 1)
        #expect(UsageAlert.due(phones: [phone], report: Self.report(99), sent: Set(due.map(\.mark)), now: Self.now).isEmpty)
        // The next period is a new window.
        #expect(UsageAlert.due(phones: [phone], report: Self.report(97, resets: Self.now + 20_000), sent: Set(due.map(\.mark)),
                               now: Self.now).count == 1)
        // A window that already reset says nothing about now.
        #expect(UsageAlert.due(phones: [phone], report: Self.report(99, resets: Self.now - 1), sent: [], now: Self.now).isEmpty)
        #expect(UsageAlert.due(phones: [Self.phone(nil)], report: Self.report(100), sent: [], now: Self.now).isEmpty)
    }

    @Test func marksGoOnceTheirWindowResets() {
        let live = "\(Self.token) Claude five_hour \(Int(Self.now) + 60)"
        let gone = "\(Self.token) Claude five_hour \(Int(Self.now) - 60)"
        let today = "\(Self.token) Claude odd \(-Int(Self.now / 86_400))"
        #expect(UsageAlert.kept(UsageAlert.parseMarks([live, gone, today, "junk"].joined(separator: "\n")), now: Self.now) == [live, today])
    }

    @Test func pushNamesTheWindowAndReplacesTheSameWindowsPush() throws {
        var report = Self.report(96)
        report.agents[0].windows.append(.init(key: "seven_day", label: "Weekly", percent: 97, resetsAt: Self.now + 90_000))
        let due = UsageAlert.due(phones: [Self.phone("95")], report: report, sent: [], now: Self.now)
        let groups = UsageAlert.byPhone(due)
        #expect(groups.count == 1 && groups[0].due.map(\.window.key) == ["seven_day", "five_hour"])
        let text = UsageAlert.text(groups[0].due, host: "mini", now: Date(timeIntervalSince1970: Self.now))
        #expect(text.title == "Claude at 97%")
        #expect(text.body.hasPrefix("Weekly window on mini, resets "))
        #expect(text.body.hasSuffix(". 5-hour is at 96%."))
        let push = OutgoingPush.usage(for: Self.phone("95"), agent: "Claude", window: "five_hour", title: text.title, body: text.body, sound: true)
        #expect(push.collapse == "usage-Claude-five_hour")
        let aps = try #require((try JSONSerialization.jsonObject(with: push.payload) as? [String: Any])?["aps"] as? [String: Any])
        #expect(aps["sound"] as? String == "default")
    }
}

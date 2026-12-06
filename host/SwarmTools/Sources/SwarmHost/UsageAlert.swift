import Foundation

/// A push when a plan window reaches the share a phone asked for, `USAGE=<percent>` in its file.
/// The hook checks on each of Claude Code's events, and each window pushes once until it resets:
/// the windows told about are kept as marks, `token agent key reset` lines in push-state/usage-alerts.
public enum UsageAlert {
    public struct Due: Equatable, Sendable {
        public var token: String
        public var agent: String
        public var window: UsageReport.Window
        public var mark: String
    }

    /// The windows each phone hasn't been told about yet, at or past its share and not reset.
    public static func due(phones: [Phone], report: UsageReport, sent: Set<String>, now: Double) -> [Due] {
        phones.flatMap { phone -> [Due] in
            guard let share = phone.usageThreshold else { return [] }
            return report.agents.flatMap { agent in
                agent.windows.compactMap { window in
                    guard window.percent >= share, (window.resetsAt ?? .infinity) > now else { return nil }
                    let mark = mark(token: phone.token, agent: agent.agent, window: window, now: now)
                    return sent.contains(mark) ? nil : Due(token: phone.token, agent: agent.agent, window: window, mark: mark)
                }
            }
        }
    }

    /// A window without a reset time is told about once a day.
    static func mark(token: String, agent: String, window: UsageReport.Window, now: Double) -> String {
        let period = window.resetsAt.map { Int($0) } ?? -Int(now / 86_400)
        return "\(token) \(agent) \(window.key) \(period)"
    }

    /// The marks still worth keeping: their window hasn't reset, or their day is within the week.
    public static func kept(_ marks: [String], now: Double) -> [String] {
        marks.filter { line in
            guard let period = line.split(separator: " ").last.flatMap({ Int($0) }) else { return false }
            return period >= 0 ? Double(period) > now : Double(-period) > now / 86_400 - 7
        }
    }

    public static func parseMarks(_ text: String) -> [String] {
        text.split(separator: "\n").map(String.init).filter { $0.split(separator: " ").count == 4 }
    }

    /// One push a phone: its windows due, fullest first.
    public static func byPhone(_ due: [Due]) -> [(token: String, due: [Due])] {
        var order: [String] = [], groups: [String: [Due]] = [:]
        for d in due {
            if groups[d.token] == nil { order.append(d.token) }
            groups[d.token, default: []].append(d)
        }
        return order.map { ($0, groups[$0]!.sorted { $0.window.percent > $1.window.percent }) }
    }

    /// "Claude at 95%", then the window, the host and when it resets, and any other window due.
    public static func text(_ due: [Due], host: String, now: Date) -> (title: String, body: String) {
        guard let first = due.first else { return ("", "") }
        var body = "\(first.window.label) window on \(host)"
        if let reset = first.window.resetsAt { body += ", resets \(UsageReport.when(Date(timeIntervalSince1970: reset), now: now))" }
        body += "."
        for d in due.dropFirst() { body += " \(d.window.label) is at \(d.window.percent)%." }
        return ("\(first.agent) at \(first.window.percent)%", body)
    }
}

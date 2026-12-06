import Foundation

/// What `swarm usage` reports: each agent's plan windows on this host, from the files the agents
/// leave there. Claude Code's status line hook writes ~/.cache/swarm/usage/limits.json; Codex
/// records its rate limits in each conversation's rollout. `--json` prints this as is, which the
/// app collects from every host for `swarm usage --all`, and swarm-command.sh prints the same.
public struct UsageReport: Codable, Equatable, Sendable {
    public var agents: [AgentUsage]

    public init(agents: [AgentUsage]) { self.agents = agents }

    public struct AgentUsage: Codable, Equatable, Sendable {
        public var agent: String
        /// When the agent last reported, in seconds since 1970.
        public var reportedAt: Double?
        public var windows: [Window]

        public init(agent: String, reportedAt: Double?, windows: [Window]) {
            self.agent = agent
            self.reportedAt = reportedAt
            self.windows = windows
        }
    }

    public struct Window: Codable, Equatable, Sendable {
        public var key: String
        public var label: String
        public var percent: Int
        public var resetsAt: Double?

        public init(key: String, label: String, percent: Int, resetsAt: Double?) {
            self.key = key
            self.label = label
            self.percent = percent
            self.resetsAt = resetsAt
        }
    }

    /// Below 80% nothing to say, to 95% close, past it about to stop: the app colors it the same.
    public enum Level: Equatable, Sendable {
        case normal, high, critical

        public init(percent: Int) {
            self = percent >= 95 ? .critical : percent >= 80 ? .high : .normal
        }
    }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: - Reading the agents' files

    /// Claude Code's status JSON, as the hook saved it: `rate_limits` holds each window.
    public static func claude(status: Data, reportedAt: Double?) -> AgentUsage? {
        guard let d = try? JSONSerialization.jsonObject(with: status) as? [String: Any],
              let rates = d["rate_limits"] as? [String: Any] else { return nil }
        let windows: [Window] = rates.compactMap { key, value in
            guard let v = value as? [String: Any], let p = (v["used_percentage"] as? NSNumber)?.doubleValue else { return nil }
            return Window(key: key, label: label(key), percent: Int(p.rounded()),
                          resetsAt: (v["resets_at"] as? NSNumber)?.doubleValue)
        }
        return windows.isEmpty ? nil : AgentUsage(agent: "Claude", reportedAt: reportedAt, windows: sorted(windows))
    }

    /// Claude's usage on this host, from the limits.json its status line hook writes.
    public static func claude(paths: Paths) -> AgentUsage? {
        let limits = paths.cache + "/usage/limits.json"
        guard let data = FileManager.default.contents(atPath: limits) else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: limits)[.modificationDate] as? Date)?.timeIntervalSince1970
        return claude(status: data, reportedAt: at)
    }

    /// A Codex rollout's last `token_count` line: `payload.rate_limits` holds primary and secondary.
    public static func codex(tokenCount line: Data, reportedAt: Double?) -> AgentUsage? {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let rates = (d["payload"] as? [String: Any])?["rate_limits"] as? [String: Any] else { return nil }
        let windows: [Window] = ["primary", "secondary"].compactMap { name in
            guard let r = rates[name] as? [String: Any], let p = (r["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let minutes = (r["window_minutes"] as? NSNumber)?.intValue ?? 0
            let key = minutes == 300 ? "five_hour" : minutes == 10080 ? "seven_day" : "\(minutes / 60)_hours"
            return Window(key: key, label: label(key), percent: Int(p.rounded()),
                          resetsAt: (r["resets_at"] as? NSNumber)?.doubleValue)
        }
        let at = (d["timestamp"] as? String).flatMap { ISO8601DateFormatter.withFraction.date(from: $0)?.timeIntervalSince1970 } ?? reportedAt
        return windows.isEmpty ? nil : AgentUsage(agent: "Codex", reportedAt: at, windows: sorted(windows))
    }

    /// The names the app shows: the 5-hour window, the weekly one, and Claude's per-model caps.
    public static func label(_ key: String) -> String {
        switch key {
        case "five_hour": "5-hour"
        case "seven_day": "Weekly"
        case "seven_day_opus": "Weekly · Opus"
        case "seven_day_sonnet": "Weekly · Sonnet"
        default: key.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Shortest window first: the 5-hour one, then the weekly ones.
    private static func sorted(_ windows: [Window]) -> [Window] {
        let order = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"]
        return windows.sorted { (order.firstIndex(of: $0.key) ?? 99, $0.key) < (order.firstIndex(of: $1.key) ?? 99, $1.key) }
    }

    // MARK: - Printing

    /// One line per window, columns lined up; with `color`, the percentage turns orange from 80%
    /// and red from 95%, as in the app. `host` leads each line for `--all`.
    public func lines(host: String? = nil, now: Date = Date(), color: Bool = false) -> [String] {
        UsageReport.table(agents.flatMap { a in a.windows.map { (host, a, $0) } }, now: now, color: color)
    }

    /// Every host's report, for `--all`: hosts that didn't answer are named under the table.
    public static func lines(hosts: [(host: String, report: UsageReport?)], now: Date = Date(), color: Bool = false) -> [String] {
        let rows = hosts.flatMap { h in (h.report?.agents ?? []).flatMap { a in a.windows.map { (Optional(h.host), a, $0) } } }
        var out = table(rows, now: now, color: color)
        for h in hosts where h.report == nil { out.append("\(h.host): didn't answer") }
        for h in hosts where h.report?.agents.isEmpty == true { out.append("\(h.host): no usage reported") }
        return out
    }

    private static func table(_ rows: [(String?, AgentUsage, Window)], now: Date, color: Bool) -> [String] {
        let hostWidth = rows.compactMap(\.0?.count).max() ?? 0
        let agentWidth = rows.map(\.1.agent.count).max() ?? 0
        let labelWidth = rows.map(\.2.label.count).max() ?? 0
        return rows.map { host, agent, window in
            let reset = window.resetsAt.map { Date(timeIntervalSince1970: $0) }
            var percent = "\(window.percent)%".leftPadded(4)
            var tail = reset.map { "resets \(when($0, now: now))" } ?? ""
            if let reset, reset < now {
                percent = "  –".leftPadded(4)
                tail = "reset \(when(reset, now: now)), nothing reported since"
            } else if color {
                switch Level(percent: window.percent) {
                case .critical: percent = "\u{1B}[1;38;5;196m\(percent)\u{1B}[0m"
                case .high: percent = "\u{1B}[1;38;5;214m\(percent)\u{1B}[0m"
                case .normal: break
                }
            }
            if let at = agent.reportedAt, now.timeIntervalSince1970 - at > 15 * 60 {
                tail += (tail.isEmpty ? "" : ", ") + "as of \(ago(now.timeIntervalSince1970 - at))"
            }
            let lead = host.map { $0.rightPadded(hostWidth) + "  " } ?? ""
            return lead + agent.agent.rightPadded(agentWidth) + "  " + window.label.rightPadded(labelWidth) + "  " + percent
                + (tail.isEmpty ? "" : "  " + tail)
        }
    }

    /// "14:00" today, "Sat 14:00" this week, "Dec 20 14:00" later.
    public static func when(_ date: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        let days = abs(date.timeIntervalSince(now)) / 86_400
        f.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : days < 6 ? "EEE HH:mm" : "MMM d HH:mm"
        return f.string(from: date)
    }

    static func ago(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        if m < 60 { return "\(m) min ago" }
        if m < 48 * 60 { return "\(m / 60) h ago" }
        return "\(m / 1440) days ago"
    }
}

/// `swarm usage --all` as the app answers it: each host's report, or why there's none.
public struct HostsUsage: Codable, Equatable, Sendable {
    public var hosts: [Entry]

    public struct Entry: Codable, Equatable, Sendable {
        public var host: String
        public var report: UsageReport?
    }
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

private extension String {
    func rightPadded(_ n: Int) -> String { count >= n ? self : self + String(repeating: " ", count: n - count) }
    func leftPadded(_ n: Int) -> String { count >= n ? self : String(repeating: " ", count: n - count) + self }
}

import Foundation

extension SessionUsage {
    /// Parses the status line JSON Claude Code passes ~/.claude/swarm-status. Decides on API key
    /// billing only once `prompt_cache` shows a reply: a resumed conversation reports old tokens.
    init?(claudeStatus json: Data) {
        guard let d = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let model = (d["model"] as? [String: Any])?["display_name"] as? String
        let effort = ((d["effort"] as? [String: Any])?["level"] as? String)?.capitalized
        let contextPercent = ((d["context_window"] as? [String: Any])?["used_percentage"] as? NSNumber)?.intValue
        let rates = d["rate_limits"] as? [String: Any] ?? [:]
        let limits: [Limit] = rates.compactMap { key, value in
            guard let v = value as? [String: Any], let p = (v["used_percentage"] as? NSNumber)?.intValue else { return nil }
            let reset = (v["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Limit(key: key, percent: p, resetsAt: reset, label: Self.claudeWindowLabels[key])
        }.sorted { $0.key < $1.key }
        let replied = d["prompt_cache"] != nil
        self.init(model: model, effort: effort, contextPercent: contextPercent, limits: limits,
                  onAPIKey: replied && d["rate_limits"] == nil)
    }

    /// Claude's plans cap some models apart from the weekly window.
    private static let claudeWindowLabels = ["seven_day_opus": "Weekly · Opus", "seven_day_sonnet": "Weekly · Sonnet"]
}

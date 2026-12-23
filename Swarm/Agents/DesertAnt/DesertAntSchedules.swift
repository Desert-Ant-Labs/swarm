import Foundation

/// A task the machine runs on its own at set times, from `da cron`.
struct ScheduledTask: Identifiable, Equatable, Sendable, Decodable {
    var id: String
    var name: String
    var prompt: String
    /// When it runs in words, "Daily at 09:00", on the machine's clock.
    var scheduleSummary: String
    var dir: String?
    var readOnly: Bool
    var enabled: Bool
    var nextRunAt: Double?
    var lastRunAt: Double?
    var lastStatus: String?
    var lastSummary: String?
    var running = false

    private enum CodingKeys: String, CodingKey {
        case id, name, prompt, scheduleSummary, dir, readOnly, enabled, nextRunAt, lastRunAt, lastStatus, lastSummary
    }

    var failed: Bool { lastStatus == "error" }
    var next: Date? { nextRunAt.map(Date.init(timeIntervalSince1970:)) }

    /// `da cron list --json`: each task under `job`, with whether it runs now.
    static func list(in json: String) -> [ScheduledTask]? {
        struct Row: Decodable { var job: ScheduledTask; var running: Bool }
        guard let rows = try? JSONDecoder().decode([Row].self, from: Data(json.utf8)) else { return nil }
        return rows.map { row in
            var task = row.job
            task.running = row.running
            return task
        }
    }
}

/// One time a task ran, from `da cron logs`.
struct ScheduledRun: Identifiable, Equatable, Sendable, Decodable {
    var runId: String
    var startedAt: Double
    var status: String
    var output: String
    var error: String?
    var id: String { runId }
    var date: Date { Date(timeIntervalSince1970: startedAt) }
}

/// When a new task runs, as the form asks for it.
struct TaskTiming: Equatable, Sendable {
    enum Repeat: String, CaseIterable, Sendable {
        case daily, weekdays, weekly, hourly, once
        var title: String {
            switch self {
            case .daily: "Every Day"
            case .weekdays: "Weekdays"
            case .weekly: "Every Week"
            case .hourly: "Every Hour"
            case .once: "Once"
            }
        }
    }

    var repeats = Repeat.daily
    var date: Date

    /// The schedule as `da cron add` takes it. A repeating one is on the machine's clock; one
    /// that runs once is an exact moment, whichever time zone the machine is in.
    func argument(calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let hour = parts.hour ?? 9, minute = parts.minute ?? 0
        let time = "\(hour < 10 ? "0" : "")\(hour):\(minute < 10 ? "0" : "")\(minute)"
        switch repeats {
        case .daily: return "daily at \(time)"
        case .weekdays: return "weekdays at \(time)"
        case .weekly: return "every \(["sun", "mon", "tue", "wed", "thu", "fri", "sat"][((parts.weekday ?? 2) - 1) % 7]) at \(time)"
        case .hourly: return "every hour"
        case .once: return date.ISO8601Format()
        }
    }
}

enum DesertAntSchedules {
    enum Action: String, Sendable { case pause, resume, run, cancel, remove = "rm" }

    static let listScript = "\(DesertAntTranscripts.path)\nda cron list --json 2>/dev/null"

    static func runsScript(_ id: String) -> String {
        "\(DesertAntTranscripts.path)\nda cron logs \(shellQuoted(id)) --limit 10 --json 2>/dev/null"
    }

    /// Prints `ok`, else what went wrong. A run is left going on its own: it can take minutes.
    static func script(_ action: Action, _ id: String) -> String {
        let command = "da cron \(action.rawValue) \(shellQuoted(id)) --json"
        let run = action == .run ? "nohup \(command) >/dev/null 2>&1 & echo ok" : "\(command) 2>&1 >/dev/null && echo ok"
        return "\(DesertAntTranscripts.path)\n\(run)"
    }

    static func addScript(prompt: String, when: String, folder: String?, model: String?, edition: String?, writable: Bool) -> String {
        var words = ["da cron add --json"]
        if let folder { words.append("--dir \(shellQuoted(folder))") }
        if let model { words.append("--model \(shellQuoted(model))") }
        if let edition { words.append("--edition \(shellQuoted(edition))") }
        if writable { words.append("--writable") }
        // After `--`, a prompt that starts with a dash isn't taken for an option.
        words.append("-- \(shellQuoted(when)) \(shellQuoted(prompt))")
        return "\(DesertAntTranscripts.path)\n\(words.joined(separator: " ")) 2>&1 >/dev/null && echo ok"
    }

    /// Nil when the command worked, else the CLI's last words.
    static func problem(in output: String) -> String? {
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.last == "ok" { return nil }
        return lines.last.map { $0.replacing(#/^[Ee]rror: /#, with: "") } ?? "The machine didn\u{2019}t say why."
    }
}

extension Conversation {
    func scheduledTasks() async -> [ScheduledTask]? {
        #if DEBUG
        if DemoMode.isOn { return DemoMode.scheduledTasks }
        #endif
        let read = RemoteCommand(.script(DesertAntSchedules.listScript), timeout: 15, retry: .idempotent, parse: ScheduledTask.list(in:))
        return (try? await ConnectionPool.shared.run(read, on: host)) ?? nil
    }

    func runs(of task: ScheduledTask) async -> [ScheduledRun] {
        #if DEBUG
        if DemoMode.isOn { return DemoMode.scheduledRuns }
        #endif
        let read = RemoteCommand(.script(DesertAntSchedules.runsScript(task.id)), timeout: 15, retry: .idempotent) {
            (try? JSONDecoder().decode([ScheduledRun].self, from: Data($0.utf8))) ?? []
        }
        return ((try? await ConnectionPool.shared.run(read, on: host)) ?? []).sorted { $0.startedAt > $1.startedAt }
    }

    /// Nil when it worked, else what went wrong.
    func perform(_ action: DesertAntSchedules.Action, on task: ScheduledTask) async -> String? {
        await schedule(DesertAntSchedules.script(action, task.id))
    }

    /// Schedules `prompt` on this chat's model, in its folder.
    func addTask(_ prompt: String, timing: TaskTiming, writable: Bool) async -> String? {
        let model = catalogModels?.first { isCurrent(($0.id, $0.name)) }?.id
        return await schedule(DesertAntSchedules.addScript(
            prompt: prompt, when: timing.argument(), folder: workingFolder, model: model,
            edition: model == nil ? nil : effortName?.lowercased(), writable: writable))
    }

    private func schedule(_ script: String) async -> String? {
        #if DEBUG
        if DemoMode.isOn { return nil }
        #endif
        let run = RemoteCommand(.script(script), timeout: 20, retry: .unsent, parse: DesertAntSchedules.problem(in:))
        do { return try await ConnectionPool.shared.run(run, on: host) } catch { return error.localizedDescription }
    }
}

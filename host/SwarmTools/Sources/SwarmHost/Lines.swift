import Foundation

/// The field separator in the state log and the commands file: plain text no name or path holds.
public let fieldSeparator = "~|~"

/// Lines in ~/.cache/swarm/state.log, which the app folds on each scan (`StateLog` in the app).
/// A session's key is its socket and name, `socket/name`, with an empty socket for the default server.
public enum StateLogLine {
    /// A session an agent started, and the session it started it from.
    public static func from(_ key: String, parent: String, at t: Int) -> String {
        join(["from", key, parent, String(t)])
    }

    public static func group(_ key: String, group: String, at t: Int) -> String {
        join(["group", key, clean(group), String(t)])
    }

    /// Whether `swarm new` started the session: 1 when it did, 0 once `swarm close` ended it.
    public static func made(_ key: String, _ made: Bool, at t: Int) -> String {
        join(["made", key, made ? "1" : "0", String(t)])
    }

    /// A value safe in a line: no field separator, tabs or line breaks. The app cleans the same way.
    public static func clean(_ value: String) -> String {
        value.replacingOccurrences(of: fieldSeparator, with: " ")
            .components(separatedBy: .newlines).joined(separator: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// The last value a field has for a session in the log, as the script's awk found it.
    public static func last(_ field: String, for key: String, in log: String) -> String? {
        var value: String?
        for line in log.split(separator: "\n", omittingEmptySubsequences: true) {
            let f = line.components(separatedBy: fieldSeparator)
            if f.count >= 3, f[0] == field, f[1] == key { value = f[2] }
        }
        return value
    }

    private static func join(_ fields: [String]) -> String { fields.joined(separator: fieldSeparator) }
}

/// Lines in ~/.cache/swarm/commands, which each open device follows live (`HostCommands` in the app):
/// `time~|~session~|~verb~|~argument`, the session as `socket/name`, empty outside tmux.
public enum CommandsLine {
    /// The file starts over past this many lines; the app follows it by name, so it finds the new one.
    public static let rotateAfter = 500

    public static func make(at t: Int, session: String, verb: String, argument: String) -> String {
        [String(t), session, verb, argument].joined(separator: fieldSeparator)
    }

    /// Appends a line for the app, starting the file over when it grew long.
    public static func append(_ line: String, paths: Paths) throws {
        Files.ensurePrivateDirectory(paths.cache)
        if Files.lineCount(paths.commands) > rotateAfter {
            _ = rename(paths.commands, paths.commands + ".old")
        }
        try Files.append(line, to: paths.commands)
    }
}

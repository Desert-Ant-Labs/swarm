import Foundation

/// Which agents each machine can run, cached per machine so the New Session menu is
/// correct right after the next launch.
@MainActor
enum AgentInstalls {
    private static let key = DefaultsKey.newSessionInstalledAgents

    /// Per host name, the kinds (raw values) of the agents found there last time.
    static var cached: [String: [String]] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
    }

    /// Asks the machine's login shell (for the user's real PATH) which agents it can
    /// run. Nil when the machine doesn't answer.
    static func find(on host: Host) async -> [String]? {
        guard let commands = try? await ConnectionPool.shared.run(lookup, on: host) else { return nil }
        let kinds = Agents.all.filter { commands.contains($0.command) }.map(\.kind.rawValue)
        var all = cached
        all[host.name] = kinds
        UserDefaults.standard.set(all, forKey: key)
        return kinds
    }

    /// The agent commands the login shell finds.
    private static var lookup: RemoteCommand<Set<String>> {
        let names = Agents.all.map { shellQuoted($0.command) }.joined(separator: " ")
        let script = "export PATH=\"$HOME/.local/bin:$PATH\"; for c in \(names); do command -v \"$c\" >/dev/null 2>&1 && echo \"@agent:$c\"; done"
        return RemoteCommand(.line("\"${SHELL:-/bin/sh}\" -lic \(shellQuoted(script)) </dev/null 2>/dev/null"),
                             timeout: 15, retry: .idempotent) { out in
            Set(out.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                let l = line.trimmingCharacters(in: .whitespaces)
                return l.hasPrefix("@agent:") ? String(l.dropFirst(7)) : nil
            })
        }
    }
}

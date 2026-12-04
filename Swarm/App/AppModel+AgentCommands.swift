import Foundation

/// What agents ask of the app with the `swarm` command, as `HostCommands` reads it from their host.
extension AppModel {
    func run(_ command: HostCommands.Command) {
        switch command.verb {
        case "open": showFile(command.argument, in: command.id)
        default: break
        }
    }

    /// `swarm open <path>`: shows a file or folder in the Files panel of the agent's session.
    /// The session stays where it is in the list: one you're looking at shows the file at once,
    /// another has it waiting when you open it.
    func showFile(_ path: String, in id: String) {
        guard let s = session(id: id), let host = hosts.host(named: s.host) else { return }
        Task { await files.openLink(path, from: [s.path], for: s, host: host, reveal: true) }
    }
}

import Foundation

/// A login shell on a machine over SSH, outside tmux. It lives only in the app: closing it
/// or quitting the app ends it. Useful where tmux's server has the wrong environment, such as
/// macOS privacy access granted to sshd but not to a tmux server started long ago.
struct AppShell: Identifiable, Hashable {
    let id: String
    let host: String
    var name: String
    /// Where the shell starts; empty for the home folder.
    let folder: String
    let created: Date

    /// `host/:shell/…`: the host comes first like a tmux session's id, so code that reads the
    /// host from an id still works. `:shell` sits where a tmux session's id names its server.
    init(host: String, name: String, folder: String) {
        self.host = host
        self.name = name
        self.folder = folder
        self.created = .now
        self.id = "\(host)/\(Self.marker)/\(UUID().uuidString)"
    }

    static let marker = ":shell"

    static func isShell(_ id: String) -> Bool { id.contains("/\(marker)/") }
}

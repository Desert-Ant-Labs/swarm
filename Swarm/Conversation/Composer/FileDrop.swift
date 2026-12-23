import Foundation

/// What becomes of a file or folder dropped on a chat, by where the agent runs and what it can open.
enum FileDrop: Equatable {
    /// Its path goes into the message.
    case path
    /// It's attached, and copied over first when the chat runs on another machine.
    case attach
    case refuse(String)

    /// - Parameters:
    ///   - takesFiles: the agent opens only what's in its folder, and takes other files with a command.
    ///   - inFolder: the file is in the agent's folder.
    static func of(name: String, isFolder: Bool, isText: @autoclosure () -> Bool, onThisMac: Bool,
                   takesFiles: Bool, inFolder: Bool, agent: String) -> FileDrop {
        if onThisMac, !takesFiles || inFolder { return .path }
        guard takesFiles else { return .attach }
        if isFolder { return .refuse("\(agent) can only open its own folder. Change it in Chat Settings, or drop files.") }
        return isText() ? .attach : .refuse("\(agent) reads text files and images, not \(name).")
    }

    static func isInside(_ path: String, folder: String?) -> Bool {
        guard let folder, !folder.isEmpty else { return false }
        let root = folder.hasSuffix("/") ? folder : folder + "/"
        return path == folder || path.hasPrefix(root)
    }
}

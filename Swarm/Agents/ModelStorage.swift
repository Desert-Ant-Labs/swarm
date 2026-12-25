import Foundation

/// Where an agent keeps the models it downloads on a machine, for one that lets you choose.
struct ModelStorage: Sendable {
    /// Nil when the agent there can't say, such as a version from before it could.
    let read: RemoteCommand<ModelLocation?>
    /// Keeps models in a folder from now on, or in the standard place for nil. Gives back why it
    /// couldn't, or nil.
    let use: @Sendable (String?) -> RemoteCommand<String?>
}

struct ModelLocation: Equatable, Sendable {
    struct Drive: Equatable, Identifiable, Sendable {
        let path: String
        let free: Int64
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

    /// The folder chosen to keep them in; nil for the standard place, on the main drive.
    var folder: String?
    /// Set in the machine's environment, which wins over a choice made here.
    var isFixed = false
    /// Room left where models go now, and what the downloaded ones there take.
    var free: Int64?
    var used: Int64 = 0
    /// Room on the main drive.
    var mainFree: Int64?
    /// The other drives that can be written to.
    var drives: [Drive] = []

    static let mainDrive = "Main Drive"

    /// A folder's name in the list: the drive's for a drive itself, else its path.
    func name(of folder: String?) -> String {
        guard let folder else { return Self.mainDrive }
        return drives.first { $0.path == folder }?.name ?? PathText.homeAbbreviated(folder)
    }

    /// "1.4TB": the unit against the number, as Desert Ant writes sizes.
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file).filter { !$0.isWhitespace }
    }

    /// Room left for a download, as the model lists show it: "85GB free".
    var room: String? { free.map { "\(Self.size($0)) free" } }

    /// What someone typed as a folder: a full path or one from home, or nil.
    static func typed(_ text: String) -> String? {
        var path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path.hasPrefix("/") || path.hasPrefix("~/") ? path : nil
    }
}

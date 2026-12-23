import Foundation

/// A file or folder on this device, listed for copying to a host.
struct LocalUpload: Sendable {
    struct File: Equatable, Sendable {
        /// Under the item's own folder or name on the host, such as `docs/notes.md`.
        let path: String
        let source: URL
        let runs: Bool
    }

    enum Failure: LocalizedError, Equatable {
        case tooMany(Int), tooLarge, unreadable
        var errorDescription: String? {
            switch self {
            case .tooMany(let limit): "That folder has more than \(limit.formatted()) files. Drop the ones you need."
            case .tooLarge: "That's over 1GB, too much to send. Drop a smaller part."
            case .unreadable: "Couldn't read that file."
            }
        }
    }

    static let maxFiles = 1_000
    static let maxBytes = 1 << 30

    /// The name it gets on the host.
    let name: String
    /// Parents before their children.
    private(set) var folders: [String] = []
    private(set) var files: [File] = []

    /// Links are left out, since they'd lead somewhere else on the host, and so is what only Finder reads.
    init(_ url: URL, maxFiles: Int = Self.maxFiles, maxBytes: Int = Self.maxBytes) throws {
        let root = url.resolvingSymlinksInPath()
        name = Self.safeName(url.lastPathComponent)
        let fm = FileManager.default
        guard let own = try? fm.attributesOfItem(atPath: root.path) else { throw Failure.unreadable }
        var bytes = 0
        func add(_ source: URL, as path: String, _ attributes: [FileAttributeKey: Any]) throws {
            bytes += (attributes[.size] as? NSNumber)?.intValue ?? 0
            guard bytes <= maxBytes else { throw Failure.tooLarge }
            guard files.count < maxFiles else { throw Failure.tooMany(maxFiles) }
            let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
            files.append(File(path: path, source: source, runs: mode & 0o100 != 0))
        }
        guard own[.type] as? FileAttributeType == .typeDirectory else {
            try add(root, as: name, own)
            return
        }
        folders = [name]
        guard let inside = fm.enumerator(atPath: root.path) else { throw Failure.unreadable }
        while let path = inside.nextObject() as? String {
            let attributes = inside.fileAttributes ?? [:]
            switch attributes[.type] as? FileAttributeType {
            case .typeDirectory?: folders.append(name + "/" + path)
            case .typeRegular? where (path as NSString).lastPathComponent != ".DS_Store":
                try add(root.appendingPathComponent(path), as: name + "/" + path, attributes)
            default: break
            }
        }
    }

    /// The name with a dash for anything that would need quoting: it goes into a message as part
    /// of a path, and an agent takes a space for the path's end.
    static func safeName(_ name: String) -> String {
        let kept = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let words = name.unicodeScalars.split { !kept.contains($0) }.map(String.init).joined(separator: "-")
        let safe = words.replacing("-.", with: ".")
        return safe.isEmpty || safe.allSatisfy({ $0 == "." }) ? "file" : safe
    }

    /// Whether a file reads as text: valid UTF-8 at its start, with no zero bytes.
    static func isText(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return isText((try? handle.read(upToCount: 8_192)) ?? Data())
    }

    static func isText(_ start: Data) -> Bool {
        guard !start.contains(0), !start.starts(with: Data("%PDF".utf8)) else { return false }
        // The read can end inside a character of up to four bytes.
        return (0...3).contains { String(data: start.dropLast($0), encoding: .utf8) != nil }
    }
}

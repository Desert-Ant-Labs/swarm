import Foundation

/// Where Swarm keeps its files on a host, all under the user's home.
public struct Paths: Sendable {
    public let home: String

    public init(home: String = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) {
        self.home = home
    }

    public var cache: String { home + "/.cache/swarm" }
    /// What can't be rebuilt, outside the cache, since cleanup tools treat ~/.cache as safe to
    /// delete. The app's HostKit moves an older install's files here (`HostPaths` in the app).
    public var state: String { home + "/.local/state/swarm" }
    /// Marks shared across devices, read by the app on each scan.
    public var stateLog: String { state + "/state.log" }
    /// What agents ask of the app, followed live by every device with Swarm open.
    public var commands: String { cache + "/commands" }
    /// Answers to requests the app ran on another host, one file per request id.
    public var replies: String { cache + "/replies" }
    public var bin: String { cache + "/bin" }
    /// The name the app gives this host, written by HostKit, so `host/name` can tell a local session.
    public var hostName: String { state + "/host" }
    /// One file per phone, named by its push token.
    public var push: String { state + "/push" }
    /// What the push hook keeps between events: each session's latest event, the last sound.
    public var pushState: String { cache + "/push-state" }
    public var pushLog: String { cache + "/push.log" }
    public var jwtCache: String { cache + "/apns.jwt" }
    public var apns: String { home + "/.config/swarm/apns" }

    public func reply(_ id: String) -> String { replies + "/" + id }
    /// Made with mkdir by the device that takes a request, so two open devices run it once.
    public func claim(_ id: String) -> String { replies + "/" + id + ".claim" }
}

public enum Files {
    /// Makes ~/.cache/swarm private, as the shell script did with umask 077 and chmod 700.
    public static func ensurePrivateDirectory(_ path: String) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
    }

    public static func read(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Appends a line, creating the file private.
    public static func append(_ line: String, to path: String) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) {
            fm.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = FileHandle(forWritingAtPath: path) else { throw CocoaError(.fileWriteNoPermission) }
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Writes a whole file private, through a temp file so a reader never sees half of it.
    public static func write(_ data: Data, to path: String) throws {
        let tmp = path + ".new.\(getpid())"
        guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(tmp, path) == 0 else {
            unlink(tmp)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    public static func lineCount(_ path: String) -> Int {
        guard let data = FileManager.default.contents(atPath: path) else { return 0 }
        return data.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 }
    }
}

import AppKit

/// A session's folder as this Mac sees it, for Finder or a code editor: the path itself when the
/// host is this Mac, else under the host's mounted home share, which is named after the user.
enum LocalFolders {
    /// Whether the host is this Mac or has a share mounted here.
    static func reachable(_ host: Host) -> Bool {
        isThisMac(host) || !shares(of: host).isEmpty
    }

    static func local(_ path: String, on host: Host, home: String, isDirectory: Bool = true) -> URL? {
        if isThisMac(host) { return URL(fileURLWithPath: path, isDirectory: isDirectory) }
        for share in shares(of: host) {
            guard share.name == host.user else { continue }
            let root = home.hasSuffix("/") ? String(home.dropLast()) : home
            guard path == root || path.hasPrefix(root + "/") else { continue }
            let rest = path.dropFirst(root.count)
            return share.mount.appendingPathComponent(String(rest.drop { $0 == "/" }), isDirectory: isDirectory)
        }
        return nil
    }

    /// Opens the folder in Finder itself, so a folder named like an app (X.app) isn't launched.
    static func openInFinder(_ url: URL) {
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    /// A Finder window on the file's folder with the file selected.
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Matches the host against localhost and this Mac's network name, which is also its tailnet name.
    private static func isThisMac(_ host: Host) -> Bool {
        let names = [host.name, host.address].map { firstLabel($0) }
        if names.contains("localhost") || host.address == "127.0.0.1" { return true }
        let mine = [firstLabel(ProcessInfo.processInfo.hostName)]
        return !Set(names).isDisjoint(with: mine)
    }

    private struct Share { let name: String; let mount: URL }

    /// The host's network shares mounted here, matched by each volume's remount URL.
    private static func shares(of host: Host) -> [Share] {
        let wanted = Set([host.name, host.address].map(firstLabel))
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeURLForRemountingKey],
                                                            options: [.skipHiddenVolumes]) ?? []
        return volumes.compactMap { volume in
            guard let remote = try? volume.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting,
                  let server = remote.host, wanted.contains(firstLabel(server)) else { return nil }
            let name = remote.path.split(separator: "/").first.map { String($0).removingPercentEncoding ?? String($0) } ?? ""
            return Share(name: name, mount: volume)
        }
    }

    private static func firstLabel(_ name: String) -> String {
        String(name.lowercased().split(separator: ".").first ?? "")
    }
}

/// The code editor folders open in, from Settings: VS Code, Cursor or Zed, whichever are
/// installed. A folder on this Mac or a mounted share opens directly; any other host's
/// opens over SSH (VS Code and Cursor through Remote-SSH, Zed through its own remoting).
enum CodeEditor: String, CaseIterable, Identifiable {
    case vscode, cursor, zed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .vscode: "VS Code"
        case .cursor: "Cursor"
        case .zed: "Zed"
        }
    }

    private var bundleID: String {
        switch self {
        case .vscode: "com.microsoft.VSCode"
        case .cursor: "com.todesktop.230313mzl4w4u92"
        case .zed: "dev.zed.Zed"
        }
    }

    private var app: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    static var installed: [CodeEditor] { allCases.filter { $0.app != nil } }

    /// The editor chosen in Settings, else the first installed one; nil with none installed.
    static var chosen: CodeEditor? {
        let saved = UserDefaults.standard.string(forKey: DefaultsKey.codeEditor).flatMap(CodeEditor.init(rawValue:))
        let installed = installed
        return saved.flatMap { installed.contains($0) ? $0 : nil } ?? installed.first
    }

    /// Opens a folder on a host: directly when this Mac sees it, else over SSH.
    func open(_ path: String, on host: Host, home: String, isDirectory: Bool = true) {
        guard let app else { return }
        if let local = LocalFolders.local(path, on: host, home: home, isDirectory: isDirectory) {
            NSWorkspace.shared.open([local], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        let target = "\(host.user)@\(host.address)"
        var components = URLComponents()
        switch self {
        case .vscode, .cursor:
            components.scheme = self == .vscode ? "vscode" : "cursor"
            components.host = "vscode-remote"
            components.path = "/ssh-remote+\(target)" + path
        case .zed:
            components.scheme = "zed"
            components.host = "ssh"
            components.path = "/\(target)" + (host.port == 22 ? "" : ":\(host.port)") + path
        }
        if let link = components.url { NSWorkspace.shared.open(link) }
    }
}

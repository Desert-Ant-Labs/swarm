import SwiftUI

/// What a repository window shows: a folder's repository on a host, opened from a
/// session's files panel, and optionally one file's changes in it.
struct GitWindowTarget: Codable, Hashable {
    static let windowID = "git"
    let host: String
    let folder: String
    /// The session whose files panel opened the window, so Open Folder shows the folder in that panel.
    let session: String?
    /// A file in `folder` whose diff opens first.
    var file: String?
    /// A file or folder (by its full path) whose history opens first.
    var history: String?
}

/// A repository in its own window: sidebar, list and diff, as a Mac git client lays it out.
struct GitWindow: View {
    let host: Host
    let target: GitWindowTarget
    @Environment(AppModel.self) private var model
    @State private var status: GitFolderStatus?
    @State private var failed = false

    var body: some View {
        Group {
            if let status {
                GitBrowser(host: host, status: status, opening: opening(in: status)) { folder in
                    if let session = target.session { model.files.go(to: folder, for: session) }
                }
            } else if failed {
                EmptyState("Not in a repository", symbol: "arrow.triangle.branch")
                    .navigationTitle("Repository")
            } else {
                Loading().navigationTitle("Repository")
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .background(Theme.canvas.ignoresSafeArea())
        .task(id: target) {
            if let found = await GitStatus.folder(target.folder, on: host) { status = found } else { failed = true }
        }
    }

    /// The file or history the window was opened for, by its path from the root.
    private func opening(in status: GitFolderStatus) -> GitBrowser.Opening? {
        let prefix = status.root + "/"
        if let history = target.history, history.hasPrefix(prefix) {
            return .history(path: String(history.dropFirst(prefix.count)))
        }
        if let name = target.file {
            let path = (target.folder as NSString).appendingPathComponent(name)
            if path.hasPrefix(prefix) { return .changes(file: String(path.dropFirst(prefix.count))) }
        }
        return nil
    }
}

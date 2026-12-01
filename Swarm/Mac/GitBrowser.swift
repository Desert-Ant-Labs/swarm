import SwiftUI

/// A repository the way a Mac git client shows it: what to look at in the sidebar
/// (uncommitted changes, what the branch adds, the history, worktrees), its files or
/// commits in the middle, and the diff or commit on the right.
struct GitBrowser: View {
    let host: Host
    let status: GitFolderStatus
    /// The page to open on: a file's changes, or a file or folder's history.
    var opening: Opening?
    /// Browses a folder in the session's files panel.
    var onOpenFolder: (String) -> Void

    enum Opening: Hashable {
        case changes(file: String)
        case history(path: String)
    }

    enum Pane: Hashable {
        case changes, branch, history
        case historyOf(String)
    }

    @State private var pane: Pane? = .changes
    @State private var file: GitFileChange?
    @State private var commit: GitCommit?
    @State private var changes: [GitFileChange] = []
    @State private var base: String?
    @State private var branch: (fork: String, files: [GitFileChange])?
    @State private var worktrees: [GitWorktree] = []
    @State private var loaded = false

    private var root: String { status.root }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } content: {
            middle
                .navigationSplitViewColumnWidth(min: 260, ideal: 340, max: 520)
        } detail: {
            NavigationStack { detail }
        }
        .tint(Theme.accent)
        .navigationTitle(status.branch)
        .navigationSubtitle(PathText.homeAbbreviated(root) + (status.isWorktree ? " · worktree" : ""))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
        .task {
            switch opening {
            case .history(let path)?: pane = .historyOf(path)
            case .changes(let name)?: pane = .changes; pendingFile = name
            case nil: break
            }
            await load()
        }
        .onChange(of: pane) { file = nil; commit = nil }
    }

    @State private var pendingFile: String?

    // MARK: - Columns

    private var sidebar: some View {
        List {
            Section {
                sidebarRow("Changes", "pencil.line", .changes, count: changes.count)
                if let base, let branch, !branch.files.isEmpty {
                    sidebarRow("Since \(base)", "arrow.triangle.branch", .branch, count: branch.files.count)
                }
                sidebarRow("History", "clock", .history)
                if case .historyOf(let path) = pane ?? .changes {
                    sidebarRow(((path.hasSuffix("/") ? String(path.dropLast()) : path) as NSString).lastPathComponent,
                               path.hasSuffix("/") ? "folder" : "doc", .historyOf(path))
                }
            } header: {
                HStack(spacing: Space.xs) {
                    Text(status.branch)
                    if status.ahead > 0 { Text("↑\(status.ahead)") }
                    if status.behind > 0 { Text("↓\(status.behind)") }
                }
            }
            if worktrees.count > 1 {
                Section("Worktrees") {
                    ForEach(worktrees) { w in
                        HStack(spacing: Space.s) {
                            Image(systemName: w.path == root ? "checkmark.circle.fill" : "square.on.square")
                                .foregroundStyle(w.dirty ? Theme.attention : .secondary)
                                .frame(width: 18)
                            Text(w.branch.isEmpty ? w.name : w.branch).lineLimit(1)
                        }
                        .padding(.vertical, Space.xxs)
                        .pickableRow(false) { onOpenFolder(w.path) }
                        .help(PathText.homeAbbreviated(w.path))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar.ignoresSafeArea())
    }

    private func sidebarRow(_ title: String, _ symbol: String, _ target: Pane, count: Int = 0) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            Text(title).lineLimit(1)
            Spacer(minLength: Space.s)
            if count > 0 { Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .padding(.vertical, Space.xxs)
        .pickableRow(pane == target) { pane = target }
    }

    @ViewBuilder private var middle: some View {
        switch pane ?? .changes {
        case .changes:
            fileList(changes, empty: loaded ? "No changes" : nil)
                .navigationTitle("Changes")
        case .branch:
            fileList(branch?.files ?? [], empty: loaded ? "Nothing new" : nil)
                .navigationTitle("Since \(base ?? "main")")
        case .history:
            GitHistoryView(host: host, root: root, path: nil, selection: $commit)
        case .historyOf(let path):
            GitHistoryView(host: host, root: root, path: path, selection: $commit)
        }
    }

    private func fileList(_ files: [GitFileChange], empty: String?) -> some View {
        List {
            ForEach(files) { f in
                GitFileRow(file: f)
                    .padding(.vertical, Space.xxs)
                    .pickableRow(file == f) { file = f }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .overlay {
            if files.isEmpty {
                if let empty { EmptyState(empty, symbol: "checkmark.circle") } else { Loading() }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch pane ?? .changes {
        case .changes:
            if let file { GitDiffPage(host: host, source: .working(root: root, file: file)).id(file) } else { placeholder("Select a file") }
        case .branch:
            if let file, let fork = branch?.fork {
                GitDiffPage(host: host, source: .branch(root: root, fork: fork, file: file)).id(file)
            } else { placeholder("Select a file") }
        case .history:
            if let commit { GitCommitView(host: host, root: root, commit: commit).id(commit) } else { placeholder("Select a commit") }
        case .historyOf(let path):
            if let commit {
                if path.hasSuffix("/") {
                    GitCommitView(host: host, root: root, commit: commit).id(commit)
                } else {
                    GitDiffPage(host: host, source: .commit(root: root, hash: commit.id,
                                                            file: GitFileChange(path: path, change: GitChange(kind: .modified)))).id(commit)
                }
            } else { placeholder("Select a commit") }
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.title3)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
    }

    // MARK: - Loading

    private func load() async {
        async let c = GitStatus.changes(in: root, on: host)
        async let w = GitStatus.worktrees(of: root, on: host)
        async let b = GitStatus.baseBranch(in: root, on: host)
        (changes, worktrees, base) = (await c, await w, await b)
        if let base, base != status.branch, !base.hasSuffix("/" + status.branch) {
            branch = await GitStatus.changes(since: base, in: root, on: host)
        } else {
            branch = nil
        }
        loaded = true
        if let name = pendingFile {
            pendingFile = nil
            file = changes.first { $0.path == name || $0.path.hasSuffix("/" + name) }
        }
    }
}

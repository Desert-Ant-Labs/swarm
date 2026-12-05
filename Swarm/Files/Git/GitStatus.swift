import Foundation

/// A file's state in its git repository: against the last commit, or within a commit.
struct GitChange: Hashable {
    enum Kind { case new, modified, deleted }
    let kind: Kind
    var added: Int?
    var removed: Int?
}

/// A changed file, by its path from the repository's root.
struct GitFileChange: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let change: GitChange

    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
}

struct GitCommit: Identifiable, Hashable {
    let id: String
    let shortHash: String
    let subject: String
    let author: String
    let date: Date
    var parents: [String] = []
    /// Branches and tags pointing here, as `git log --decorate` names them: "HEAD -> main", "origin/main", "tag: v1.2".
    var refs: [String] = []

    var isMerge: Bool { parents.count > 1 }
}

/// What a commit page shows beyond the log line: the whole message and who committed it.
struct GitCommitDetail: Hashable {
    var body: String
    var email: String
    var committer: String
    var committed: Date
}

/// A working tree of a repository: the main checkout or a linked worktree.
struct GitWorktree: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let branch: String
    let isMain: Bool
    var dirty = false
    var ahead = 0
    var behind = 0

    var name: String { (path as NSString).lastPathComponent }
}

/// The changes inside a folder, added up: lines added and removed, and files new or removed.
struct GitFolderSummary: Equatable {
    var added = 0
    var removed = 0
    var newFiles = 0
    var deletedFiles = 0

    mutating func add(_ change: GitChange) {
        added += change.added ?? 0
        removed += change.removed ?? 0
        if change.kind == .new { newFiles += 1 }
        if change.kind == .deleted { deletedFiles += 1 }
    }
}

/// What git says about one folder: its repository and branch, its files' changes,
/// and the subfolders with changes inside.
struct GitFolderStatus: Equatable {
    var root = ""
    var branch = ""
    var ahead = 0
    var behind = 0
    /// Whether anything in the repository is uncommitted, not just in this folder.
    var repoDirty = false
    /// A linked worktree rather than the main checkout.
    var isWorktree = false
    var files: [String: GitChange] = [:]
    /// What changed inside each subfolder, by its name.
    var folders: [String: GitFolderSummary] = [:]

    var deleted: [String] { files.filter { $0.value.kind == .deleted }.map(\.key).sorted() }
}

/// Reads git on a host. Read-only: nothing here stages, commits or discards.
enum GitStatus {
    private static let timeout: Double = 10
    private static let git = "git -c core.quotepath=off"

    /// The folder's repository, branch and changes, in one round trip. Nil outside a repository.
    static func folder(_ folder: String, on host: Host) async -> GitFolderStatus? {
        let script = """
        \(inFolder(folder)) 2>/dev/null || exit 0
        \(git) rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
        echo "@@swarm:root"; \(git) rev-parse --show-toplevel
        echo "@@swarm:prefix"; \(git) rev-parse --show-prefix
        echo "@@swarm:branch"; \(git) symbolic-ref --short -q HEAD || \(git) rev-parse --short HEAD
        echo "@@swarm:ab"; \(git) rev-list --left-right --count HEAD...@{u} 2>/dev/null
        echo "@@swarm:dirty"; \(git) status --porcelain 2>/dev/null | head -n 1
        echo "@@swarm:gitdir"; \(git) rev-parse --absolute-git-dir
        echo "@@swarm:status"; \(git) status --porcelain=v1 --untracked-files=all --no-renames -- . 2>/dev/null
        echo "@@swarm:numstat"; \(git) diff --numstat --no-renames HEAD -- . 2>/dev/null
        """
        return try? await ConnectionPool.shared.run(read(script, parse: folderStatus(from:)), on: host)
    }

    /// `folder`'s output as a status. Nil outside a repository, where the script prints nothing.
    static func folderStatus(from out: String) -> GitFolderStatus? {
        guard out.contains("@@swarm:status") else { return nil }
        let sections = Self.sections(out)
        var status = GitFolderStatus()
        status.root = sections["@root"]?.first ?? ""
        status.branch = sections["@branch"]?.first ?? ""
        if let ab = sections["@ab"]?.first?.split(whereSeparator: \.isWhitespace), ab.count == 2 {
            status.ahead = Int(ab[0]) ?? 0
            status.behind = Int(ab[1]) ?? 0
        }
        status.repoDirty = !(sections["@dirty"] ?? []).isEmpty
        status.isWorktree = sections["@gitdir"]?.first?.contains("/.git/worktrees/") == true
        let prefix = sections["@prefix"]?.first ?? ""
        for (path, change) in changes(status: sections["@status"] ?? [], numstat: sections["@numstat"] ?? []) where path.hasPrefix(prefix) {
            let relative = String(path.dropFirst(prefix.count))
            if let slash = relative.firstIndex(of: "/") {
                status.folders[String(relative[..<slash]), default: GitFolderSummary()].add(change)
            } else {
                status.files[relative] = change
            }
        }
        return status
    }

    /// Every uncommitted change in the repository, by path.
    static func changes(in root: String, on host: Host) async -> [GitFileChange] {
        let script = """
        \(inFolder(root)) || exit 1
        echo "@@swarm:status"; \(git) status --porcelain=v1 --untracked-files=all --no-renames 2>/dev/null
        echo "@@swarm:numstat"; \(git) diff --numstat --no-renames HEAD 2>/dev/null
        """
        let command = read(script) { out in
            let sections = Self.sections(out)
            return changes(status: sections["@status"] ?? [], numstat: sections["@numstat"] ?? [])
                .map { GitFileChange(path: $0.key, change: $0.value) }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return (try? await ConnectionPool.shared.run(command, on: host)) ?? []
    }

    /// Every working tree of the repository, the main checkout first, each with whether it
    /// has uncommitted changes and how far it is from its upstream.
    static func worktrees(of root: String, on host: Host) async -> [GitWorktree] {
        let script = """
        \(inFolder(root)) || exit 1
        { \(git) worktree list --porcelain 2>/dev/null; echo; } | while IFS= read -r line; do
          case $line in
            "worktree "*) w=${line#worktree }; b="" ;;
            "branch refs/heads/"*) b=${line#branch refs/heads/} ;;
            "detached") b="" ;;
            "") [ -n "$w" ] && { d=$(git -C "$w" status --porcelain 2>/dev/null | head -n 1); ab=$(git -C "$w" rev-list --left-right --count HEAD...@{u} 2>/dev/null); printf '%s\t%s\t%s\t%s\n' "$w" "$b" "${d:+1}" "$ab"; }; w="" ;;
          esac
        done
        """
        let command = read(script) { out in
            out.split(separator: "\n").enumerated().compactMap { i, line -> GitWorktree? in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 3 else { return nil }
                let ab = f.count > 4 ? (Int(f[3]) ?? 0, Int(f[4]) ?? 0) : (0, 0)
                return GitWorktree(path: f[0], branch: f[1], isMain: i == 0, dirty: f[2] == "1", ahead: ab.0, behind: ab.1)
            }
        }
        return (try? await ConnectionPool.shared.run(command, on: host)) ?? []
    }

    /// The branch new work starts from: local main or master, else the remote's default.
    static func baseBranch(in root: String, on host: Host) async -> String? {
        let cmd = "\(inFolder(root)) && for b in main master; do git rev-parse -q --verify \"refs/heads/$b\" >/dev/null && { echo $b; exit 0; }; done; git symbolic-ref --short -q refs/remotes/origin/HEAD"
        let command = read(cmd) { out -> String? in
            let branch = out.trimmingCharacters(in: .whitespacesAndNewlines)
            return branch.isEmpty ? nil : branch
        }
        return try? await ConnectionPool.shared.run(command, on: host)
    }

    /// What the current branch, with its uncommitted work, adds to `base`: every file
    /// changed since they forked, and the commit they forked at.
    static func changes(since base: String, in root: String, on host: Host) async -> (fork: String, files: [GitFileChange])? {
        let script = """
        \(inFolder(root)) || exit 1
        fork=$(\(git) merge-base HEAD \(shellQuoted(base)) 2>/dev/null) || exit 1
        echo "@@swarm:fork"; echo "$fork"
        echo "@@swarm:names"; \(git) diff --name-status --no-renames "$fork" 2>/dev/null
        echo "@@swarm:untracked"; \(git) ls-files --others --exclude-standard 2>/dev/null
        echo "@@swarm:numstat"; \(git) diff --numstat --no-renames "$fork" 2>/dev/null
        """
        let command = read(script) { out -> (fork: String, files: [GitFileChange])? in
            let sections = Self.sections(out)
            guard let fork = sections["@fork"]?.first else { return nil }
            var files = nameStatus(sections["@names"] ?? [], numstat: sections["@numstat"] ?? [])
            files += (sections["@untracked"] ?? []).map { GitFileChange(path: unquoted($0), change: GitChange(kind: .new)) }
            return (fork, files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending })
        }
        return try? await ConnectionPool.shared.run(command, on: host)
    }

    /// Commits on the current branch, newest first: `count` of them after skipping `skip`,
    /// only those touching `path` (following renames) when given, only those whose message,
    /// author or hash matches `query` when given.
    static func log(in root: String, skip: Int = 0, count: Int = 100, path: String? = nil, query: String? = nil,
                    on host: Host) async -> [GitCommit] {
        var args = "-\(count) --skip=\(skip) --format='%H%x1f%h%x1f%s%x1f%an%x1f%ct%x1f%P%x1f%D'"
        if let q = query?.trimmingCharacters(in: .whitespaces), !q.isEmpty {
            let pattern = shellQuoted(NSRegularExpression.escapedPattern(for: q))
            // Message or author; a hash prefix finds its commit too.
            let isHash = q.count >= 4 && q.allSatisfy(\.isHexDigit)
            args += isHash ? " \(shellQuoted(q)) -1 --no-walk" : " -i --grep=\(pattern) --author=\(pattern)"
        }
        if let path { args += " --follow -- \(shellQuoted(path))" }
        let cmd = "\(inFolder(root)) && \(git) log \(args) 2>/dev/null"
        let command = read(cmd) { out in
            out.split(separator: "\n").compactMap { line -> GitCommit? in
                let f = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 5, let t = TimeInterval(f[4]) else { return nil }
                let parents = f.count > 5 ? f[5].split(separator: " ").map(String.init) : []
                let refs = f.count > 6 ? f[6].components(separatedBy: ", ").filter { !$0.isEmpty } : []
                return GitCommit(id: f[0], shortHash: f[1], subject: f[2], author: f[3], date: Date(timeIntervalSince1970: t),
                                 parents: parents, refs: refs)
            }
        }
        return (try? await ConnectionPool.shared.run(command, on: host)) ?? []
    }

    /// A commit's whole message and committer.
    static func detail(of commit: String, in root: String, on host: Host) async -> GitCommitDetail? {
        let cmd = "\(inFolder(root)) && \(git) show -s --format='%ae%x1f%cn%x1f%ct%x1f%b' \(shellQuoted(commit)) 2>/dev/null"
        let command = read(cmd) { out -> GitCommitDetail? in
            let f = out.split(separator: "\u{1f}", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4 else { return nil }
            return GitCommitDetail(body: f[3].trimmingCharacters(in: .whitespacesAndNewlines), email: f[0], committer: f[1],
                                   committed: Date(timeIntervalSince1970: TimeInterval(f[2]) ?? 0))
        }
        return try? await ConnectionPool.shared.run(command, on: host)
    }

    /// The patch for one source, with `context` unchanged lines around each change (nil for the whole file).
    /// Git's histogram diff reads better than a plain one: moved blocks stay whole.
    static func patch(_ source: GitDiffSource, context: Int? = 3, on host: Host) async -> GitPatch {
        let u = "-U\(context ?? 1_000_000)"
        let opts = "--no-color --no-ext-diff --histogram --find-renames \(u)"
        let cmd: String
        switch source {
        case .working(let root, let file), .branch(let root, _, let file):
            let base: String = if case .branch(_, let fork, _) = source { shellQuoted(fork) } else { "HEAD" }
            let path = shellQuoted(file.path)
            // An untracked file has nothing to compare in git: diff it against nothing.
            cmd = """
            \(inFolder(root)) || exit 0
            if \(git) ls-files --error-unmatch -- \(path) >/dev/null 2>&1 || ! [ -e \(path) ]; then
              \(git) diff \(opts) \(base) -- \(path)
            else
              \(git) diff \(opts) --no-index -- /dev/null \(path); true
            fi
            """
        case .commit(let root, let hash, let file):
            cmd = "\(inFolder(root)) && \(git) show --format= -m --first-parent \(opts) \(shellQuoted(hash)) -- \(shellQuoted(file.path))"
        }
        return await patch(cmd, on: host)
    }

    /// Every file's changes in a commit, against its first parent.
    static func patch(of commit: String, in root: String, on host: Host) async -> GitPatch {
        let cmd = "\(inFolder(root)) && \(git) show --format= -m --first-parent --no-color --no-ext-diff --histogram --find-renames -U3 \(shellQuoted(commit))"
        return await patch(cmd, on: host)
    }

    /// Runs a diff with its output cut at 4 MB, so a huge diff can't stall the connection. A big
    /// diff takes longer than the other reads. Empty when the host didn't answer.
    private static func patch(_ cmd: String, on host: Host) async -> GitPatch {
        let command = read("{ \(cmd)\n} 2>/dev/null | head -c 4194304", timeout: 20, parse: GitPatch.parse)
        return (try? await ConnectionPool.shared.run(command, on: host)) ?? GitPatch(files: [])
    }

    /// The files a commit changed.
    static func files(of commit: String, in root: String, on host: Host) async -> [GitFileChange] {
        let rev = shellQuoted(commit)
        let script = """
        \(inFolder(root)) || exit 1
        echo "@@swarm:names"; \(git) show --format= --no-renames --name-status \(rev) 2>/dev/null
        echo "@@swarm:numstat"; \(git) show --format= --no-renames --numstat \(rev) 2>/dev/null
        """
        let command = read(script) { out in
            let sections = Self.sections(out)
            return nameStatus(sections["@names"] ?? [], numstat: sections["@numstat"] ?? [])
        }
        return (try? await ConnectionPool.shared.run(command, on: host)) ?? []
    }

    /// A file's text at a revision, by its path from the root; empty when it isn't there.
    static func file(_ path: String, at revision: String, in root: String, on host: Host) async -> String {
        let cmd = "\(inFolder(root)) && \(git) show \(shellQuoted(revision + ":" + path)) 2>/dev/null"
        return (try? await ConnectionPool.shared.run(read(cmd) { $0 }, on: host)) ?? ""
    }

    /// Nothing here writes, so every command may run again on a fresh connection. Sent as a
    /// script, so the multi-line ones run under `sh` whatever the login shell.
    private static func read<Output>(_ script: String, timeout: Double = timeout,
                                     parse: @escaping @Sendable (String) -> Output) -> RemoteCommand<Output> {
        RemoteCommand(.script(script), timeout: timeout, retry: .idempotent, parse: parse)
    }

    // MARK: - Parsing

    /// Lines under each marker, keyed "@name". Markers print as "@@swarm:name", since a bare
    /// "@" also starts real output, such as an `@scope/` folder.
    static func sections(_ out: String) -> [String: [String]] {
        var result: [String: [String]] = [:]
        var current = ""
        for line in out.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            if line.hasPrefix("@@swarm:") { current = "@" + line.dropFirst(8); result[current] = []; continue }
            result[current, default: []].append(line)
        }
        return result
    }

    /// Porcelain status lines and numstat lines, as changes by path.
    static func changes(status: [String], numstat lines: [String]) -> [String: GitChange] {
        let counts = numstat(lines)
        var result: [String: GitChange] = [:]
        for line in status where line.count > 3 {
            let code = String(line.prefix(2))
            let path = unquoted(String(line.dropFirst(3)))
            let kind: GitChange.Kind = code == "??" || code.contains("A") ? .new : code.contains("D") ? .deleted : .modified
            result[path] = GitChange(kind: kind, added: counts[path]?.0, removed: counts[path]?.1)
        }
        return result
    }

    /// `--name-status` lines and numstat lines, as changes in their order.
    private static func nameStatus(_ lines: [String], numstat numstatLines: [String]) -> [GitFileChange] {
        let counts = numstat(numstatLines)
        return lines.compactMap { line -> GitFileChange? in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let path = unquoted(parts[1])
            let kind: GitChange.Kind = parts[0].hasPrefix("A") ? .new : parts[0].hasPrefix("D") ? .deleted : .modified
            return GitFileChange(path: path, change: GitChange(kind: kind, added: counts[path]?.0, removed: counts[path]?.1))
        }
    }

    private static func numstat(_ lines: [String]) -> [String: (Int?, Int?)] {
        var counts: [String: (Int?, Int?)] = [:]
        for line in lines {
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { continue }
            counts[unquoted(parts[2])] = (Int(parts[0]), Int(parts[1]))
        }
        return counts
    }

    /// Git quotes a path with unusual characters.
    private static func unquoted(_ s: String) -> String {
        guard s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") else { return s }
        return String(s.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }
}

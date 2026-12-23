import Foundation

/// A file as it was before one of the chat's edits, from the history the Desert Ant CLI keeps.
struct FileVersion: Identifiable, Equatable, Sendable {
    let id: String
    /// The edit that followed it, in the CLI's words: "edited notes.md (+1 line)".
    let summary: String
    let at: Date?
    /// Its size, to tell that its text came over whole.
    var bytes: Int? = nil

    func isWhole(_ text: String) -> Bool { bytes.map { $0 == text.utf8.count } ?? true }
}

/// The CLI's edit history for a working folder: `history/index.json`, and each edit's text before
/// and after in `history/blobs`. Read directly, and added to only to keep what a restore replaces.
enum DesertAntHistory {
    /// The versions of the file at `path`, relative to the folder, newest first. An edit that
    /// made the file has none before it.
    static func versions(of path: String, in json: String) -> [FileVersion] {
        let root = try? JSONSerialization.jsonObject(with: Data(json.utf8))
        // CLI 1.2.0 wrote the bare list.
        let entries = root as? [[String: Any]] ?? (root as? [String: Any])?["entries"] as? [[String: Any]] ?? []
        return entries.reversed().compactMap { e in
            guard e["relativePath"] as? String == path, e["existedBefore"] as? Bool != false,
                  let id = e["id"] as? String, isID(id) else { return nil }
            let summary = e["toolName"] as? String == restoreTool ? "restored an earlier version" : e["summary"] as? String ?? "edited"
            return FileVersion(id: id, summary: summary, at: (e["timestamp"] as? String).flatMap { try? Date($0, strategy: .iso8601) },
                               bytes: e["beforeBytesCount"] as? Int)
        }
    }

    /// An id names a file in `blobs`, so nothing else passes for one.
    static func isID(_ id: String) -> Bool { id.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) != nil }

    static let restoreTool = "client_restore"

    /// Sets `$h` to the folder's history: where `da paths` says, or by the names `da` gives its
    /// state folders for a CLI too old to say.
    private static func find(_ root: String, _ dir: String?) -> String {
        if let dir { return "h=\(shellQuoted(dir))" }
        return """
        h="$HOME/Library/Application Support/desertant/workspaces/"\(shellQuoted(LineLocks.stateFolder(for: root, caseless: true)))/history
        [ -d "$h" ] || h="${XDG_STATE_HOME:-$HOME/.local/state}/desertant/workspaces/"\(shellQuoted(LineLocks.stateFolder(for: root, caseless: false)))/history
        """
    }

    static func listScript(root: String, dir: String? = nil) -> String { find(root, dir) + "\ncat \"$h/index.json\" 2>/dev/null || echo '[]'" }

    /// Prints a version's text, and fails without its file.
    static func textScript(root: String, dir: String? = nil, id: String) -> String { find(root, dir) + "\ncat \"$h/blobs/\"\(shellQuoted(id)).before" }

    /// Records the file's text now in the history, before a restore replaces it with version
    /// `id`: its bytes and the version's in `blobs`, and an entry in the index, written under the
    /// index's lock by the spec's rules with every other entry kept as it was. Only for a CLI
    /// that takes direct writes.
    static func recordScript(root: String, dir: String, path: String, restoring id: String, new: String = "restore_" + UUID().uuidString.prefix(8)) -> String {
        find(root, dir) + "\nperl -e \(shellQuoted(recorder)) \"$h\" \(shellQuoted(root)) \(shellQuoted(path)) \(shellQuoted(id)) \(shellQuoted(new))"
    }

    private static let recorder = #"""
    use strict; use warnings; use Fcntl qw(:DEFAULT :flock); use JSON::PP; use Cwd qw(realpath); use File::Basename; use IO::Handle; use POSIX qw(strftime);
    my ($h, $root, $path, $id, $new) = @ARGV;
    for ($id, $new) { die "bad id\n" unless /\A[A-Za-z0-9_-]{1,64}\z/; }
    die "bad path\n" if $path =~ m{\A/|(\A|/)\.\.(/|\z)};
    my $file = "$root/$path";
    my ($base, $dir) = (realpath($root), realpath(dirname($file)));
    die "outside the folder\n" unless defined $base && defined $dir && ($dir eq $base || index($dir, "$base/") == 0) && !-l $file && -f $file;
    sub slurp { open(my $in, '<:raw', $_[0]) or die "$_[0]: $!\n"; local $/; my $d = <$in>; close $in; return defined $d ? $d : ''; }
    sub put { my ($to, $d) = @_; my $tmp = "$to.swarm.$$";
        sysopen(my $out, $tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600) or die "$tmp: $!\n"; binmode $out;
        print $out $d; $out->flush; $out->sync; close $out or die "write: $!\n";
        rename($tmp, $to) or do { unlink $tmp; die "rename: $!\n" }; }
    sysopen(my $lock, "$h/index.json.lock", O_RDWR | O_CREAT | O_NOFOLLOW, 0600) or die "lock file: $!\n";
    my $waited = 0;
    until (flock($lock, LOCK_EX | LOCK_NB)) { die "history is busy\n" if $waited >= 2; select(undef, undef, undef, 0.05); $waited += 0.05; }
    my $json = JSON::PP->new->utf8->canonical->pretty;
    my $doc = $json->decode(slurp("$h/index.json"));
    $doc = { schemaVersion => 1, entries => $doc } if ref $doc eq 'ARRAY';
    my $list = $doc->{entries};
    die "no such version\n" unless grep { $_->{id} eq $id && $_->{relativePath} eq $path } @$list;
    my ($now, $then) = (slurp($file), slurp("$h/blobs/$id.before"));
    my (%a, %b); $a{$_}++ for split /\n/, $now; $b{$_}++ for split /\n/, $then;
    my ($added, $removed) = (0, 0);
    for (keys %b) { my $n = $b{$_} - ($a{$_} // 0); $added += $n if $n > 0; }
    for (keys %a) { my $n = $a{$_} - ($b{$_} // 0); $removed += $n if $n > 0; }
    put("$h/blobs/$new.before", $now); put("$h/blobs/$new.after", $then);
    push @$list, { id => $new, relativePath => $path, toolName => 'client_restore', summary => 'restored ' . basename($path),
        existedBefore => JSON::PP::true, addedLines => $added, removedLines => $removed,
        beforeBytesCount => length $now, afterBytesCount => length $then, timestamp => strftime('%Y-%m-%dT%H:%M:%SZ', gmtime) };
    put("$h/index.json", $json->encode($doc));
    print "ok\n";
    """#
}

extension Conversation {
    /// Where `path` is in this chat's working folder, for a chat whose CLI keeps a history of it.
    func historyPath(_ path: String) -> String? {
        guard let root = lockBook?.root else { return nil }
        return LineLocks.relative(path, in: root)
    }

    /// Whether a restore can keep what it replaces: the CLI takes direct writes to its files.
    var canRestoreVersions: Bool {
        #if DEBUG
        if DemoMode.isOn { return true }
        #endif
        return reportedSettings.can(all: DesertAntFiles.locksWrite)
    }

    /// The versions of a file from before each of the chat's edits.
    func versions(of path: String) async throws -> [FileVersion] {
        guard let root = lockBook?.root, let rel = historyPath(path) else { return [] }
        #if DEBUG
        if DemoMode.isOn { return DemoFiles.versions }
        #endif
        let dir = await desertAntPaths()?.historyDir
        let read = RemoteCommand(.script(DesertAntHistory.listScript(root: root, dir: dir)), timeout: 10, retry: .idempotent) {
            DesertAntHistory.versions(of: rel, in: $0)
        }
        return try await ConnectionPool.shared.run(read, on: host)
    }

    func text(of version: FileVersion) async throws -> String {
        guard let root = lockBook?.root else { return "" }
        #if DEBUG
        if DemoMode.isOn { return DemoFiles.versionText }
        #endif
        let dir = await desertAntPaths()?.historyDir
        let read = RemoteCommand(.script(DesertAntHistory.textScript(root: root, dir: dir, id: version.id)), timeout: 10, retry: .idempotent) { $0 }
        let text = try await ConnectionPool.shared.run(read, on: host)
        guard version.isWhole(text) else { throw SwarmError.other("This version isn't plain text.") }
        return text
    }

    /// Keeps the file's saved text in the history before a restore. Whether it did.
    func record(_ path: String, restoring version: FileVersion) async -> Bool {
        guard let root = lockBook?.root, let rel = historyPath(path) else { return false }
        #if DEBUG
        if DemoMode.isOn { return true }
        #endif
        guard canRestoreVersions, let dir = await desertAntPaths()?.historyDir else { return false }
        let run = RemoteCommand(.script(DesertAntHistory.recordScript(root: root, dir: dir, path: rel, restoring: version.id)), timeout: 10,
                                retry: .unsent) { $0.contains("ok") }
        return (try? await ConnectionPool.shared.run(run, on: host)) == true
    }
}

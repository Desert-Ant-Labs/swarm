import Foundation

/// The Desert Ant CLI's files, read and written directly by the CLI's integration spec
/// (desert-ant-cli docs/integration), in place of slash commands typed into a chat.
enum DesertAntFiles {
    // MARK: Paths

    /// Where a working folder's files are, from `da paths --json`.
    struct Paths: Equatable, Sendable {
        var locksFile: String?
        var permissionsFile: String?
        var commandsDir: String?
        var globalCommandsDir: String?
        var historyDir: String?
    }

    static func paths(in json: String) -> Paths? {
        guard let d = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        let w = d["workspace"] as? [String: Any]
        return Paths(locksFile: w?["locksFile"] as? String, permissionsFile: w?["permissionsFile"] as? String,
                     commandsDir: w?["commandsDir"] as? String, globalCommandsDir: d["globalCommandsDir"] as? String,
                     historyDir: w?["historyDir"] as? String)
    }

    static func pathsScript(root: String) -> String {
        "\(DesertAntTranscripts.path)\nda paths --json --dir \(shellQuoted(root)) 2>/dev/null"
    }

    // MARK: Writing JSON files

    /// One change to a JSON file's top-level object.
    enum Op {
        /// Sets `key` when the file has none.
        case fallback(String, Any)
        case set(String, Any)
        /// Appends to the list at `key`, unless an entry already matches `match` (or equals the value).
        case append(String, Any, match: [String: Any]? = nil)
        /// Takes the entries equal to the value out of the list at `key`.
        case remove(String, Any)
        /// Takes the entries whose fields all equal `match` out of the list at `key`.
        case removeMatching(String, [String: Any])
        /// Sets fields of the entries whose fields all equal the first dictionary's.
        case update(String, [String: Any], [String: Any])

        var json: [String: Any] {
            switch self {
            case .fallback(let k, let v): ["op": "fallback", "key": k, "value": v]
            case .set(let k, let v): ["op": "set", "key": k, "value": v]
            case .append(let k, let v, let m): ["op": "append", "key": k, "value": v, "match": m ?? NSNull()]
            case .remove(let k, let v): ["op": "remove", "key": k, "value": v]
            case .removeMatching(let k, let m): ["op": "removeMatching", "key": k, "match": m]
            case .update(let k, let m, let fields): ["op": "update", "key": k, "match": m, "value": fields]
            }
        }
    }

    /// Changes a JSON file on the host by the spec's write rules: under an exclusive `flock` on
    /// `<file>.lock` (opened without following links, tried for up to 2s), the file read fresh,
    /// the changes made with every other field kept, then written to a 0600 temp file beside it,
    /// synced and renamed over it, its folder made 0700 if it's new. A file that's a bare list,
    /// as CLI 1.2.0 wrote `locks.json`, becomes `{ "schemaVersion": 1, <listKey>: [...] }`. Perl,
    /// since it has `flock` on macOS and Linux alike and JSON::PP in its core.
    static func writeScript(file: String, listKey: String? = nil, ops: [Op]) -> String {
        let all = [Op.fallback("schemaVersion", 1)] + ops
        let data = (try? JSONSerialization.data(withJSONObject: all.map(\.json), options: [.sortedKeys])) ?? Data("[]".utf8)
        return "perl -e \(shellQuoted(perlWriter)) \(shellQuoted(file)) \(shellQuoted(listKey ?? "")) "
            + shellQuoted(String(decoding: data, as: UTF8.self))
    }

    private static let perlWriter = #"""
    use strict; use warnings; use Fcntl qw(:DEFAULT :flock); use JSON::PP; use File::Basename; use File::Path qw(make_path); use IO::Handle;
    my ($file, $listKey, $opsJSON) = @ARGV;
    my $dir = dirname($file);
    make_path($dir, { mode => 0700 }) unless -d $dir;
    sysopen(my $lock, "$file.lock", O_RDWR | O_CREAT | O_NOFOLLOW, 0600) or die "lock file: $!\n";
    my $waited = 0;
    until (flock($lock, LOCK_EX | LOCK_NB)) { die "$file is busy\n" if $waited >= 2; select(undef, undef, undef, 0.05); $waited += 0.05; }
    my $json = JSON::PP->new->utf8->canonical->pretty;
    my $same = JSON::PP->new->utf8->canonical->allow_nonref;
    my $doc = {};
    if (open(my $in, '<', $file)) {
        local $/; my $raw = <$in>; close $in;
        if (defined $raw && $raw =~ /\S/) {
            my $d = $json->decode($raw);
            if (ref $d eq 'ARRAY') { die "unexpected list in $file\n" unless length $listKey; $doc = { $listKey => $d }; } else { $doc = $d; }
        }
    }
    sub matches { my ($e, $m) = @_; return 0 unless ref $e eq 'HASH'; for my $k (keys %$m) { return 0 unless $same->encode($e->{$k}) eq $same->encode($m->{$k}); } return 1; }
    for my $o (@{ $json->decode($opsJSON) }) {
        my ($op, $k) = ($o->{op}, $o->{key});
        if ($op eq 'fallback') { $doc->{$k} = $o->{value} unless exists $doc->{$k}; next; }
        if ($op eq 'set') { $doc->{$k} = $o->{value}; next; }
        $doc->{$k} = [] unless ref $doc->{$k} eq 'ARRAY';
        my $v = $same->encode($o->{value});
        if ($op eq 'append') {
            my $m = $o->{match};
            push @{ $doc->{$k} }, $o->{value} unless grep { (ref $m eq 'HASH' && matches($_, $m)) || $same->encode($_) eq $v } @{ $doc->{$k} };
        } elsif ($op eq 'remove') {
            $doc->{$k} = [ grep { $same->encode($_) ne $v } @{ $doc->{$k} } ];
        } elsif ($op eq 'removeMatching') {
            $doc->{$k} = [ grep { !matches($_, $o->{match}) } @{ $doc->{$k} } ];
        } elsif ($op eq 'update') {
            for my $e (@{ $doc->{$k} }) { next unless matches($e, $o->{match}); $e->{$_} = $o->{value}{$_} for keys %{ $o->{value} }; }
        } else { die "unknown change $op\n"; }
    }
    my $tmp = "$file.swarm.$$";
    sysopen(my $out, $tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600) or die "temp file: $!\n";
    print $out $json->encode($doc); $out->flush; $out->sync; close $out or die "write: $!\n";
    rename($tmp, $file) or do { unlink $tmp; die "rename: $!\n" };
    print "ok\n";
    """#

    // MARK: Permissions

    /// An allow rule as `permissions.json` keeps it, from the words the chat shows it in:
    /// `edit:docs/*.md` and a bare path are write rules, `git:stage` is one too, `web:` a
    /// network rule and `run:` a command.
    static func rule(_ shown: String) -> [String: Any]? {
        let s = shown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()
        func rest() -> String { String(s[s.index(after: s.firstIndex(of: ":")!)...]).trimmingCharacters(in: .whitespaces) }
        if lower.hasPrefix("web:") { return ["kind": "network", "pattern": rest().lowercased()] }
        if lower.hasPrefix("edit:") { return ["kind": "write", "pattern": rest()] }
        if lower.hasPrefix("run:") { return ["kind": "command", "pattern": "run:" + rest()] }
        if lower.hasPrefix("git:") { return ["kind": "write", "pattern": lower] }
        return ["kind": "write", "pattern": s]
    }

    /// The changes to `permissions.json` that make `change`, or nil for one it doesn't hold:
    /// auto-edit for this chat alone, the web and the rest stay commands.
    static func permissionOps(for change: ChatSettingChange, from current: ChatSettings) -> [Op]? {
        // A file the CLI hasn't written yet gets every field the schema asks for.
        let versions: [Op] = [.fallback("version", 1), .fallback("autoEdit", false), .fallback("allowWeb", false),
                              .fallback("rules", [Any]()), .fallback("protectedPaths", [Any]())]
        switch change {
        case .autoEdit(.project): return versions + [.set("autoEdit", true)]
        // Off for the project clears the saved setting; off for this chat alone is the chat's own state.
        case .autoEdit(.off) where current.autoEdit == .project: return versions + [.set("autoEdit", false)]
        case .allow(let shown):
            guard let rule = rule(shown) else { return nil }
            return versions + [.append("rules", rule, match: rule)]
        case .disallow(let shown):
            guard let rule = rule(shown) else { return nil }
            return versions + [.removeMatching("rules", rule)]
        case .clearAllowList: return versions + [.set("rules", [Any]())]
        case .protect(let path): return versions + [.append("protectedPaths", path)]
        case .unprotect(let path): return versions + [.remove("protectedPaths", path)]
        case .clearProtected: return versions + [.set("protectedPaths", [Any]())]
        default: return nil
        }
    }

    /// The capabilities a chat needs before Swarm writes its permissions: the CLI takes the
    /// write and applies it to the next edit.
    static let permissionsWrite = ["direct-permissions-write", "live-file-watch", "paths-discovery"]
    static let locksWrite = ["direct-locks-write", "live-file-watch", "paths-discovery"]
}

extension ChatSettings {
    /// Whether the chat reports every one of `capabilities`.
    func can(all capabilities: [String]) -> Bool { capabilities.allSatisfy(can) }
}

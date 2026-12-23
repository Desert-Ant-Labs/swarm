import Foundation
import Observation
import SwiftUI

extension EnvironmentValues {
    /// The locks of the chat whose files a pane shows.
    @Entry var lockBook: LockBook? = nil
}

/// Text in a file that a Desert Ant chat leaves alone: an edit that changes it asks first, even
/// with auto-edit or a rule. A lock holds the text, not its line numbers: the chat may write
/// above and below it, and the lock moves with the text. Either set in the chat with `/lock` and
/// kept in its state folder with the text it holds, or written into the file as
/// `<!-- da:lock -->` … `<!-- da:unlock -->`.
struct LineLock: Identifiable, Hashable, Codable, Sendable {
    let id: String
    /// Relative to the chat's working folder.
    let path: String
    /// From 1, inclusive.
    let start: Int
    let end: Int
    let label: String?
    /// The first line with words in it, to name the lock.
    let anchor: String
    /// Written into the file, so it's unlocked by taking the markers out rather than with `/unlock`.
    let inline: Bool
    /// The locked lines as the chat saved them, which place the lock as the file changes.
    var text: String? = nil

    func overlaps(_ lo: Int, _ hi: Int) -> Bool { start <= hi && end >= lo }

    var lines: String { start == end ? "Line \(start)" : "Lines \(start)–\(end)" }
}

/// Reads and changes a chat's locks the way `da chat` keeps them.
enum LineLocks {
    // MARK: Inline markers

    /// The locks written into `text`: `<!-- da:lock -->` up to `<!-- da:unlock -->` or the end, or
    /// a single line when the marker follows other text on it (`# Title <!-- da:lock -->`).
    /// `//` and `#` comments count too, as the CLI reads them.
    static func inline(in text: String, path: String) -> [LineLock] {
        let lines = text.components(separatedBy: "\n")
        var found: [LineLock] = []
        var open: (start: Int, label: String?)?
        for (i, raw) in lines.enumerated() {
            let n = i + 1
            let lower = raw.trimmingCharacters(in: .whitespaces).lowercased()
            let unlocks = lower.contains("da:unlock")
            if !unlocks, let marker = lower.range(of: "da:lock") {
                if hasTextBefore(String(lower[..<marker.lowerBound])) {
                    found.append(make(path, n, n, label(raw), lines, inline: true))
                } else if open == nil {
                    open = (n, label(raw))
                }
            } else if unlocks, let o = open {
                found.append(make(path, o.start, n, o.label, lines, inline: true))
                open = nil
            }
        }
        if let o = open { found.append(make(path, o.start, lines.count, o.label, lines, inline: true)) }
        return found
    }

    private static func hasTextBefore(_ prefix: String) -> Bool {
        let p = prefix.trimmingCharacters(in: .whitespaces)
        for opener in ["<!--", "//", "/*", "#"] where p.hasSuffix(opener) {
            return !p.dropLast(opener.count).trimmingCharacters(in: .whitespaces).isEmpty
        }
        return !p.isEmpty
    }

    private static func label(_ line: String) -> String? {
        guard let r = line.range(of: "da:lock", options: .caseInsensitive) else { return nil }
        var rest = String(line[r.upperBound...])
        if let end = rest.range(of: "-->") { rest = String(rest[..<end.lowerBound]) }
        if let end = rest.range(of: "*/") { rest = String(rest[..<end.lowerBound]) }
        let clean = rest.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-")))
        return clean.isEmpty ? nil : String(clean.prefix(60))
    }

    private static func make(_ path: String, _ start: Int, _ end: Int, _ label: String?, _ lines: [String], inline: Bool) -> LineLock {
        LineLock(id: "inline_\(start)_\(end)", path: path, start: start, end: end, label: label,
                 anchor: anchor(lines, start, end), inline: inline)
    }

    private static func anchor(_ lines: [String], _ start: Int, _ end: Int) -> String {
        let lo = max(0, start - 1), hi = min(lines.count, end)
        guard lo < hi else { return "" }
        let words = lines[lo..<hi].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && !$0.lowercased().contains("da:lock") } ?? ""
        return words.count > 72 ? String(words.prefix(69)) + "..." : words
    }

    /// Where a lock's text is in `lines` now: the place nearest its saved lines where its text
    /// stands whole, as the chat finds it after an edit. The saved lines when its text isn't
    /// there, or when it saved none.
    static func placed(_ lock: LineLock, in lines: [String]) -> LineLock {
        guard let text = lock.text else { return lock }
        let want = text.components(separatedBy: "\n").map(trimmedCR)
        guard !want.isEmpty, want.count <= lines.count else { return lock }
        let have = lines.map(trimmedCR)
        var best: Int?
        for i in 0...(have.count - want.count) where have[i] == want[0] && Array(have[i..<(i + want.count)]) == want {
            if best.map({ abs(i + 1 - lock.start) < abs($0 + 1 - lock.start) }) ?? true { best = i }
        }
        guard let best else { return lock }
        return LineLock(id: lock.id, path: lock.path, start: best + 1, end: best + want.count, label: lock.label,
                        anchor: lock.anchor, inline: lock.inline, text: lock.text)
    }

    private static func trimmedCR(_ s: String) -> String { s.hasSuffix("\r") ? String(s.dropLast()) : s }

    // MARK: The chat's own

    /// The locks in the chat's `locks.json`: `{ "schemaVersion": 1, "locks": [...] }`, or the bare
    /// list CLI 1.2.0 wrote.
    static func stored(in json: String) -> [LineLock] {
        let any = try? JSONSerialization.jsonObject(with: Data(json.utf8))
        guard let list = any as? [[String: Any]] ?? (any as? [String: Any])?["locks"] as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let id = d["id"] as? String, let path = d["relativePath"] as? String,
                  let start = (d["startLine"] as? NSNumber)?.intValue else { return nil }
            let end = (d["endLine"] as? NSNumber)?.intValue ?? start
            return LineLock(id: id, path: path, start: start, end: max(start, end), label: d["label"] as? String,
                            anchor: d["anchorText"] as? String ?? "", inline: false,
                            text: (d["lockedText"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    /// The folder in the chat's state directory that keeps a working folder's locks, as
    /// `da chat` names it: the folder's name, then a hash of its path, lowercased on a Mac.
    static func stateFolder(for root: String, caseless: Bool) -> String {
        var path = root.replacingOccurrences(of: "\\", with: "/")
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        let key = caseless ? path.lowercased() : path
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let name = (path as NSString).lastPathComponent
        let slug = String(name.unicodeScalars.map { s -> Character in
            CharacterSet.alphanumerics.contains(s) || s == "-" || s == "_" ? Character(s) : "-"
        }.prefix(32)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return (slug.isEmpty ? "workspace" : slug) + "-" + String(format: "%016llx", hash)
    }

    /// Prints the working folder's `locks.json`: in Application Support on a Mac, the XDG state
    /// folder elsewhere.
    static func readScript(root: String) -> String {
        let mac = shellQuoted(stateFolder(for: root, caseless: true))
        let other = shellQuoted(stateFolder(for: root, caseless: false))
        return """
        f="$HOME/Library/Application Support/desertant/workspaces/"\(mac)/locks.json
        [ -f "$f" ] || f="${XDG_STATE_HOME:-$HOME/.local/state}/desertant/workspaces/"\(other)/locks.json
        cat "$f" 2>/dev/null || echo '[]'
        """
    }

    // MARK: Writing locks.json

    /// A new lock's entry, as the spec has a client write it: the text of its lines, verbatim,
    /// and the first line with words as its anchor.
    static func entry(path: String, start: Int, end: Int, in text: String, now: Date = .now,
                      id: String = "lock_" + UUID().uuidString.prefix(8)) -> [String: Any] {
        let lines = text.components(separatedBy: "\n").map(trimmedCR)
        let lo = max(1, min(start, lines.count)), hi = max(lo, min(end, lines.count))
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return ["id": id, "relativePath": path, "startLine": lo, "endLine": hi, "label": NSNull(),
                "anchorText": anchor(lines, lo, hi), "lockedText": lines[(lo - 1)..<hi].joined(separator: "\n"),
                "source": "user", "createdAt": iso.string(from: now)]
    }

    /// A change to `locks.json` made on the host by the spec's rules: under an exclusive
    /// `flock` on `locks.json.lock` (opened without following links, tried for up to 2s), the
    /// file read fresh, the change made with every other field kept, then written to a 0600
    /// temp file beside it and renamed over it. Perl, since it has `flock` on macOS and Linux
    /// alike and JSON::PP in its core.
    enum Change {
        case add([String: Any])
        case remove(id: String)
    }

    static func writeScript(file: String, change: Change) -> String {
        let (op, arg): (String, String) = switch change {
        case .add(let entry):
            ("add", String(data: (try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys])) ?? Data(), encoding: .utf8) ?? "{}")
        case .remove(let id): ("remove", id)
        }
        return "perl -e \(shellQuoted(perlWriter)) \(shellQuoted(file)) \(op) \(shellQuoted(arg))"
    }

    private static let perlWriter = #"""
    use strict; use warnings; use Fcntl qw(:DEFAULT :flock); use JSON::PP; use File::Basename; use File::Path qw(make_path); use IO::Handle;
    my ($file, $op, $arg) = @ARGV;
    my $dir = dirname($file);
    make_path($dir, { mode => 0700 }) unless -d $dir;
    sysopen(my $lock, "$file.lock", O_RDWR | O_CREAT | O_NOFOLLOW, 0600) or die "lock file: $!\n";
    my $waited = 0;
    until (flock($lock, LOCK_EX | LOCK_NB)) { die "locks.json is busy\n" if $waited >= 2; select(undef, undef, undef, 0.05); $waited += 0.05; }
    my $json = JSON::PP->new->utf8->canonical->pretty;
    my $doc = { schemaVersion => 1, locks => [] };
    if (open(my $in, '<', $file)) {
        local $/; my $raw = <$in>; close $in;
        if (defined $raw && $raw =~ /\S/) { my $d = $json->decode($raw); $doc = ref $d eq 'ARRAY' ? { schemaVersion => 1, locks => $d } : $d; }
    }
    $doc->{schemaVersion} //= 1;
    $doc->{locks} = [] unless ref $doc->{locks} eq 'ARRAY';
    if ($op eq 'add') { push @{ $doc->{locks} }, $json->decode($arg); }
    elsif ($op eq 'remove') { $doc->{locks} = [ grep { ($_->{id} // '') ne $arg } @{ $doc->{locks} } ]; }
    else { die "unknown change $op\n"; }
    my $tmp = "$file.swarm.$$";
    sysopen(my $out, $tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600) or die "temp file: $!\n";
    print $out $json->encode($doc); $out->flush; $out->sync; close $out or die "write: $!\n";
    rename($tmp, $file) or do { unlink $tmp; die "rename: $!\n" };
    print "ok\n";
    """#

    /// The working folder's `locks.json`, from `da paths --json`.
    static func locksFile(inPaths json: String) -> String? {
        let d = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        return (d?["workspace"] as? [String: Any])?["locksFile"] as? String
    }

    // MARK: Commands

    static func lockCommand(path: String, start: Int, end: Int) -> String {
        "/lock \(argument(path)) \(start == end ? "\(start)" : "\(start)-\(end)")"
    }

    static func unlockCommand(path: String, start: Int, end: Int) -> String {
        "/unlock \(argument(path)) \(start == end ? "\(start)" : "\(start)-\(end)")"
    }

    /// A path as one argument: quoted when it has a space.
    private static func argument(_ path: String) -> String {
        path.contains(where: \.isWhitespace) ? "\"\(path.replacingOccurrences(of: "\"", with: "\\\""))\"" : path
    }

    /// `path` relative to the working folder, or nil outside it. A Mac's `/private/tmp` and
    /// `/tmp` are the same folder, so either form matches.
    static func relative(_ path: String, in root: String) -> String? {
        func plain(_ p: String) -> String { p.hasPrefix("/private/") ? String(p.dropFirst("/private".count)) : p }
        let base = plain(root).hasSuffix("/") ? plain(root) : plain(root) + "/"
        let path = plain(path)
        guard path.hasPrefix(base), path.count > base.count else { return nil }
        return String(path.dropFirst(base.count))
    }
}

/// A Desert Ant chat's locks for the files it works on, read from its state folder and kept
/// fresh while a file of its folder is open.
@MainActor @Observable
final class LockBook {
    let conversation: Conversation
    /// The working folder the locks are for.
    private(set) var root: String
    private(set) var stored: [LineLock] = []
    @ObservationIgnored private var reading = false
    #if DEBUG
    @ObservationIgnored private var demoUntouched = true
    #endif

    init(conversation: Conversation, root: String) {
        self.conversation = conversation
        self.root = root
    }

    /// Every lock on a file: the chat's own and the ones written into its text.
    func locks(for path: String, text: String) -> [LineLock] {
        guard let rel = LineLocks.relative(path, in: root) else { return [] }
        let lines = text.components(separatedBy: "\n")
        let own = stored.filter { $0.path == rel }.map { LineLocks.placed($0, in: lines) }
        return (own + LineLocks.inline(in: text, path: rel)).sorted { $0.start < $1.start }
    }

    private var settings: ChatSettings { conversation.reportedSettings }
    /// The working folder's `locks.json`, from `da paths --json` once the CLI has it.
    @ObservationIgnored private var locksFile: (root: String, path: String)?

    func refresh() async {
        if let folder = conversation.workingFolder, folder != root {
            root = folder
            stored = []
            locksFile = nil
        }
        #if DEBUG
        if DemoMode.isOn {
            // A lock saved two lines off, as after an edit above it, so the demo shows it found by its text.
            if stored.isEmpty, demoUntouched {
                stored = [LineLock(id: "lock_demo", path: "post.md", start: 1, end: 1, label: nil,
                                   anchor: "A €2,000 Mac mini runs Qwen4 at 689 tok/s, 1.7x llama.cpp.", inline: false,
                                   text: "A €2,000 Mac mini runs Qwen4 at 689 tok/s, 1.7x llama.cpp.")]
            }
            return
        }
        #endif
        // A chat that lists its locks in its status file needs no read of its own.
        if settings.can("status-locks") {
            let locks = settings.locks ?? []
            if locks != stored { stored = locks }
            return
        }
        guard !reading else { return }
        reading = true
        defer { reading = false }
        let script = await file().map { "cat \(shellQuoted($0)) 2>/dev/null || echo '[]'" } ?? LineLocks.readScript(root: root)
        let read = RemoteCommand(.script(script), timeout: 10, retry: .idempotent, parse: LineLocks.stored(in:))
        if let locks = try? await ConnectionPool.shared.run(read, on: conversation.host), locks != stored {
            stored = locks
        }
    }

    /// The folder's `locks.json` as `da paths --json` names it, for a CLI with `paths-discovery`.
    private func file() async -> String? {
        guard settings.can("paths-discovery") else { return nil }
        if let locksFile, locksFile.root == root { return locksFile.path }
        let cmd = "\(DesertAntTranscripts.path)\nda paths --json --dir \(shellQuoted(root)) 2>/dev/null"
        let read = RemoteCommand(.script(cmd), timeout: 10, retry: .idempotent, parse: LineLocks.locksFile(inPaths:))
        guard let path = try? await ConnectionPool.shared.run(read, on: conversation.host) else { return nil }
        locksFile = (root, path)
        return path
    }

    /// Locks lines of `path`, whose text is `text`. A CLI that takes direct writes gets the lock
    /// in `locks.json`, with its text; an older one gets `/lock`.
    func lock(path: String, start: Int, end: Int, text: String) async {
        guard let rel = LineLocks.relative(path, in: root) else { return }
        #if DEBUG
        if DemoMode.isOn {
            stored.append(LineLock(id: "lock_\(start)", path: rel, start: start, end: end, label: nil, anchor: "", inline: false))
            return
        }
        #endif
        if settings.can("direct-locks-write"), let file = await file() {
            let entry = LineLocks.entry(path: rel, start: start, end: end, in: text)
            stored.append(LineLock(id: entry["id"] as? String ?? "", path: rel, start: start, end: end, label: nil,
                                   anchor: entry["anchorText"] as? String ?? "", inline: false, text: entry["lockedText"] as? String))
            await write(file, .add(entry))
        } else {
            await send(LineLocks.lockCommand(path: rel, start: start, end: end))
        }
    }

    func unlock(_ lock: LineLock) async {
        guard !lock.inline else { return }
        stored.removeAll { $0.id == lock.id }
        #if DEBUG
        demoUntouched = false
        if DemoMode.isOn { return }
        #endif
        if settings.can("direct-locks-write"), let file = await file() {
            await write(file, .remove(id: lock.id))
        } else {
            await send(LineLocks.unlockCommand(path: lock.path, start: lock.start, end: lock.end))
        }
    }

    private func write(_ file: String, _ change: LineLocks.Change) async {
        let run = RemoteCommand(.script(LineLocks.writeScript(file: file, change: change)), timeout: 10, retry: .unsent,
                                parse: { $0 })
        _ = try? await ConnectionPool.shared.run(run, on: conversation.host)
        try? await Task.sleep(for: .milliseconds(300))
        await refresh()
    }

    /// Sends the command, then reads the locks back once the chat has saved them.
    private func send(_ command: String) async {
        try? await conversation.send(command)
        for delay in [400, 1200] {
            try? await Task.sleep(for: .milliseconds(delay))
            await refresh()
        }
    }
}

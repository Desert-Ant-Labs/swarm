import Foundation
import Observation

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
    var start: Int
    var end: Int
    let label: String?
    /// The first line with words in it, to name the lock.
    var anchor: String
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
    static func placed(_ lock: LineLock, in lines: [String]) -> LineLock { found(lock, in: lines) ?? lock }

    /// The same, or nil when the text isn't there.
    private static func found(_ lock: LineLock, in lines: [String]) -> LineLock? {
        guard let text = lock.text else { return nil }
        let want = text.components(separatedBy: "\n").map(trimmedCR)
        guard !want.isEmpty, want.count <= lines.count else { return nil }
        let have = lines.map(trimmedCR)
        var best: Int?
        for i in 0...(have.count - want.count) where have[i] == want[0] && Array(have[i..<(i + want.count)]) == want {
            if best.map({ abs(i + 1 - lock.start) < abs($0 + 1 - lock.start) }) ?? true { best = i }
        }
        guard let best else { return nil }
        var at = lock
        at.start = best + 1
        at.end = best + want.count
        return at
    }

    /// A lock after you edited the file from `old` to `new`: on its text where that still stands
    /// whole, otherwise on what its lines became, with their new text. Nil once all of it is
    /// deleted. Only the chat is held to a lock, so your edit inside one stays locked as you leave it.
    static func carried(_ lock: LineLock, from old: [String], to new: [String]) -> LineLock? {
        if let still = found(lock, in: new) { return still }
        // Changed by something else before you edited: its lines may be others by now, so it's left as saved.
        guard old != new, lock.text == nil || found(lock, in: old) != nil else { return lock }
        let was = placed(lock, in: old)
        guard was.start >= 1, was.end <= old.count else { return lock }
        // Each old line that's still there, at its new place.
        var kept: [Int: Int] = [:]
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let i, _, _): inserted.insert(i)
            }
        }
        var j = 0
        for i in old.indices where !removed.contains(i) {
            while inserted.contains(j) { j += 1 }
            kept[i] = j
            j += 1
        }
        let above = (0..<(was.start - 1)).last { kept[$0] != nil }.map { kept[$0]! + 1 } ?? 0
        let below = (was.end..<max(was.end, old.count)).first { kept[$0] != nil }.map { kept[$0]! } ?? new.count
        var lo = above, hi = below
        // Blank lines at the edges belong to the gap around the block.
        while lo < hi, new[lo].allSatisfy(\.isWhitespace) { lo += 1 }
        while hi > lo, new[hi - 1].allSatisfy(\.isWhitespace) { hi -= 1 }
        guard lo < hi else { return nil }
        var now = lock
        now.start = lo + 1
        now.end = hi
        now.anchor = anchor(new, lo + 1, hi)
        now.text = new[lo..<hi].map(trimmedCR).joined(separator: "\n")
        return now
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

    /// Every lock on a file: the chat's own and the ones written into its text. `saved` is the
    /// file as last saved, which places a lock whose text you're changing.
    func locks(for path: String, text: String, saved: String) -> [LineLock] {
        guard let rel = LineLocks.relative(path, in: root) else { return [] }
        let mine = stored.filter { $0.path == rel }
        let lines = text.components(separatedBy: "\n")
        let old = mine.isEmpty || text == saved ? lines : saved.components(separatedBy: "\n")
        let own = mine.compactMap { LineLocks.carried($0, from: old, to: lines) }
        return (own + LineLocks.inline(in: text, path: rel)).sorted { $0.start < $1.start }
    }

    private var settings: ChatSettings { conversation.reportedSettings }

    func refresh() async {
        if let folder = conversation.workingFolder, folder != root {
            root = folder
            stored = []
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

    private func file() async -> String? { await conversation.desertAntPaths()?.locksFile }

    /// Locks lines of `path`, whose text is `text`. A CLI that takes direct writes gets the lock
    /// in `locks.json`, with its text; an older one gets `/lock`.
    func lock(path: String, start: Int, end: Int, text: String) async {
        guard let rel = LineLocks.relative(path, in: root) else { return }
        #if DEBUG
        if DemoMode.isOn {
            let lines = text.components(separatedBy: "\n")[(start - 1)..<end].joined(separator: "\n")
            stored.append(LineLock(id: "lock_\(start)", path: rel, start: start, end: end, label: nil, anchor: "", inline: false, text: lines))
            return
        }
        #endif
        if settings.can(all: DesertAntFiles.locksWrite), let file = await file() {
            let entry = LineLocks.entry(path: rel, start: start, end: end, in: text)
            stored.append(LineLock(id: entry["id"] as? String ?? "", path: rel, start: start, end: end, label: nil,
                                   anchor: entry["anchorText"] as? String ?? "", inline: false, text: entry["lockedText"] as? String))
            await write(file, .append("locks", entry, match: ["id": entry["id"] ?? ""]))
        } else {
            await send(LineLocks.lockCommand(path: rel, start: start, end: end))
        }
    }

    /// Keeps a file's locks on their text after you saved an edit: a lock you changed the text of
    /// holds the new text. Needs a chat that takes direct writes.
    func carry(_ path: String, from old: String, to new: String) async {
        guard let rel = LineLocks.relative(path, in: root) else { return }
        let before = old.components(separatedBy: "\n"), after = new.components(separatedBy: "\n")
        var ops: [DesertAntFiles.Op] = []
        for (i, lock) in stored.enumerated() where lock.path == rel {
            guard let now = LineLocks.carried(lock, from: before, to: after), now != lock else { continue }
            stored[i] = now
            ops.append(.update("locks", ["id": lock.id], ["startLine": now.start, "endLine": now.end, "anchorText": now.anchor]
                               .merging(now.text.map { ["lockedText": $0] } ?? [:]) { $1 }))
        }
        #if DEBUG
        if DemoMode.isOn { return }
        #endif
        guard !ops.isEmpty, settings.can(all: DesertAntFiles.locksWrite), let file = await file() else { return }
        await conversation.writeDesertAntFile(file, listKey: "locks", ops: ops)
    }

    func unlock(_ lock: LineLock) async {
        guard !lock.inline else { return }
        stored.removeAll { $0.id == lock.id }
        #if DEBUG
        demoUntouched = false
        if DemoMode.isOn { return }
        #endif
        if settings.can(all: DesertAntFiles.locksWrite), let file = await file() {
            await write(file, .removeMatching("locks", ["id": lock.id]))
        } else {
            await send(LineLocks.unlockCommand(path: lock.path, start: lock.start, end: lock.end))
        }
    }

    private func write(_ file: String, _ op: DesertAntFiles.Op) async {
        await conversation.writeDesertAntFile(file, listKey: "locks", ops: [.fallback("locks", [Any]()), op])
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

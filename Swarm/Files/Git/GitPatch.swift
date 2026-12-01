import Foundation

/// A unified diff as git prints it, read into files, hunks and numbered lines, with the
/// words that changed inside each changed line picked out.
struct GitPatch: Hashable {
    var files: [File]

    struct File: Identifiable, Hashable {
        var id: String { path }
        /// The path after the change; for a removed file, before it.
        var path: String
        /// The path before, when the file moved.
        var oldPath: String?
        var isNew = false
        var isDeleted = false
        var isBinary = false
        var hunks: [Hunk] = []

        var name: String { (path as NSString).lastPathComponent }
        var folder: String { (path as NSString).deletingLastPathComponent }
        var added: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .added }.count } }
        var removed: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .removed }.count } }
        var lineCount: Int { hunks.reduce(0) { $0 + $1.lines.count } }
    }

    struct Hunk: Identifiable, Hashable {
        let id: Int
        let oldStart: Int
        let newStart: Int
        /// The function or section git names after the `@@`.
        let section: String
        var lines: [Line]
    }

    struct Line: Identifiable, Hashable {
        enum Kind: Hashable { case context, added, removed }
        let id: Int
        let kind: Kind
        let text: String
        let old: Int?
        let new: Int?
        /// Character ranges that differ from the paired line on the other side.
        var changed: [Range<Int>] = []
        /// Git's "No newline at end of file" after this line.
        var noNewline = false
    }

    // MARK: - Reading

    /// Reads `git diff` or `git show --format=` output.
    static func parse(_ text: String) -> GitPatch {
        var files: [File] = []
        var file: File?
        var hunk: Hunk?
        var oldLine = 0, newLine = 0, lineID = 0, hunkID = 0

        func closeHunk() {
            if let h = hunk { file?.hunks.append(withWordChanges(h)) }
            hunk = nil
        }
        func closeFile() {
            closeHunk()
            if let f = file { files.append(f) }
            file = nil
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("diff --git ") {
                closeFile()
                file = File(path: pathFromDiffHeader(line))
                continue
            }
            guard file != nil else { continue }
            if hunk == nil || line.hasPrefix("@@") {
                if line.hasPrefix("@@"), let m = line.firstMatch(of: #/^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@ ?(.*)$/#) {
                    closeHunk()
                    oldLine = Int(m.output.1) ?? 0
                    newLine = Int(m.output.2) ?? 0
                    hunk = Hunk(id: hunkID, oldStart: oldLine, newStart: newLine, section: String(m.output.3), lines: [])
                    hunkID += 1
                    continue
                }
                if line.hasPrefix("new file") { file?.isNew = true }
                else if line.hasPrefix("deleted file") { file?.isDeleted = true }
                else if line.hasPrefix("rename from ") { file?.oldPath = String(line.dropFirst(12)) }
                else if line.hasPrefix("rename to ") { file?.path = String(line.dropFirst(10)) }
                else if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { file?.isBinary = true }
                else if line.hasPrefix("+++ "), line != "+++ /dev/null" { file?.path = unprefixed(String(line.dropFirst(4))) }
                else if line.hasPrefix("--- "), line != "--- /dev/null", file?.isDeleted == true { file?.path = unprefixed(String(line.dropFirst(4))) }
                continue
            }
            guard let first = line.first else { continue }
            switch first {
            case "+":
                hunk?.lines.append(Line(id: lineID, kind: .added, text: String(line.dropFirst()), old: nil, new: newLine))
                newLine += 1
            case "-":
                hunk?.lines.append(Line(id: lineID, kind: .removed, text: String(line.dropFirst()), old: oldLine, new: nil))
                oldLine += 1
            case " ":
                hunk?.lines.append(Line(id: lineID, kind: .context, text: String(line.dropFirst()), old: oldLine, new: newLine))
                oldLine += 1; newLine += 1
            case "\\":
                if let last = hunk?.lines.indices.last { hunk?.lines[last].noNewline = true }
            default:
                continue
            }
            lineID += 1
        }
        closeFile()
        return GitPatch(files: files)
    }

    /// "diff --git a/x b/x": the path after `b/`, which holds even when it has spaces.
    private static func pathFromDiffHeader(_ line: String) -> String {
        let rest = line.dropFirst("diff --git ".count)
        if let r = rest.range(of: " b/", options: .backwards) { return String(rest[r.upperBound...]) }
        return String(rest)
    }

    private static func unprefixed(_ s: String) -> String {
        var s = s
        if s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2 { s = String(s.dropFirst().dropLast()) }
        if s.hasPrefix("a/") || s.hasPrefix("b/") { s = String(s.dropFirst(2)) }
        if let tab = s.firstIndex(of: "\t") { s = String(s[..<tab]) }
        return s
    }

    // MARK: - Word changes

    /// Pairs each run of removed lines with the added lines after it, one for one, and
    /// marks the words that differ, when the two lines are alike enough to compare.
    private static func withWordChanges(_ hunk: Hunk) -> Hunk {
        var h = hunk
        var i = 0
        while i < h.lines.count {
            guard h.lines[i].kind == .removed else { i += 1; continue }
            var removedEnd = i
            while removedEnd < h.lines.count, h.lines[removedEnd].kind == .removed { removedEnd += 1 }
            var addedEnd = removedEnd
            while addedEnd < h.lines.count, h.lines[addedEnd].kind == .added { addedEnd += 1 }
            let pairs = min(removedEnd - i, addedEnd - removedEnd)
            for k in 0..<pairs {
                let r = i + k, a = removedEnd + k
                if let (old, new) = wordChanges(h.lines[r].text, h.lines[a].text) {
                    h.lines[r].changed = old
                    h.lines[a].changed = new
                }
            }
            i = max(addedEnd, i + 1)
        }
        return h
    }

    /// The changed character ranges in each line, or nil when the lines share too little
    /// for a word-level view to help.
    static func wordChanges(_ old: String, _ new: String) -> ([Range<Int>], [Range<Int>])? {
        guard old.count < 1000, new.count < 1000 else { return nil }
        let a = tokens(old), b = tokens(new)
        let diff = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        let sameChars = a.enumerated().filter { !removed.contains($0.offset) }.reduce(0) { $0 + $1.element.count }
        let longest = max(old.count, new.count)
        guard longest > 0, Double(sameChars) / Double(longest) > 0.35 else { return nil }
        return (ranges(a, marked: removed), ranges(b, marked: inserted))
    }

    /// Words, runs of spaces, and single punctuation marks.
    private static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var currentKind = -1
        for ch in s {
            let kind = ch.isLetter || ch.isNumber || ch == "_" ? 0 : ch.isWhitespace ? 1 : 2
            if kind == currentKind, kind != 2 {
                current.append(ch)
            } else {
                if !current.isEmpty { out.append(current) }
                current = String(ch)
                currentKind = kind
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Merges the marked tokens into character ranges.
    private static func ranges(_ tokens: [String], marked: Set<Int>) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var offset = 0
        for (i, t) in tokens.enumerated() {
            let r = offset..<(offset + t.count)
            if marked.contains(i) {
                if let last = out.last, last.upperBound == r.lowerBound { out[out.count - 1] = last.lowerBound..<r.upperBound }
                else { out.append(r) }
            }
            offset += t.count
        }
        return out
    }
}

import Foundation

/// A chat step's change found in the file as it is now, to point out when the file is opened from
/// the step. A step says what it replaced, not where, and the file may have changed since.
enum StepChange {
    /// Agents' edits are kept up to this many characters. Taking a cut one out would lose the rest.
    static let longest = 12_000

    /// `text` before the step's edits, or nil when none of them is in it any more, or the step
    /// wrote the whole file, where everything would be the change.
    static func find(_ edits: [ToolCall.Change], in text: String, by agent: String) -> HostChange? {
        var before = text, whole = true
        for edit in edits.reversed() where edit.old.count < longest && edit.new.count < longest {
            if edit.old.isEmpty, before.hasPrefix(edit.new) { continue }
            before = takeOut(edit, of: before, whole: &whole)
        }
        return before == text ? nil : HostChange(before: before, after: text, by: agent, canUndo: whole)
    }

    /// `whole` turns false when only some of the edit's lines are left, which can't be undone.
    private static func takeOut(_ edit: ToolCall.Change, of text: String, whole: inout Bool) -> String {
        if edit.new.contains(where: { !$0.isWhitespace }), let range = text.range(of: edit.new) {
            // Twice in the file, it could be either.
            if text.range(of: edit.new, range: text.index(after: range.lowerBound)..<text.endIndex) == nil {
                return text.replacingCharacters(in: range, with: edit.old)
            }
            return text
        }
        // Edited again since: the parts that are still there.
        var lines = text.components(separatedBy: "\n")
        for part in parts(of: edit).reversed() {
            if let range = part.place(in: lines) {
                lines.replaceSubrange(range, with: part.old)
                continue
            }
            let left = part.survivors(in: lines)
            guard !left.isEmpty else { continue }
            whole = false
            for (index, range) in left.enumerated().reversed() { lines.replaceSubrange(range, with: index == 0 ? part.old : []) }
        }
        return lines.joined(separator: "\n")
    }

    /// Lines replaced together, with up to three unchanged ones on each side to find them by.
    private struct Part {
        var above: [String], old: [String], new: [String], below: [String]

        /// Where the new lines are, when that's one place only.
        func place(in lines: [String]) -> Range<Int>? {
            // Lines taken out leave only what was around them, so both sides have to be there.
            guard !new.isEmpty else {
                guard !above.isEmpty, !below.isEmpty, let at = only(above + below, in: lines) else { return nil }
                return at + above.count..<at + above.count
            }
            guard new.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
            for (head, tail) in [(above, below), (above, []), ([], below), ([], [])] {
                if let at = only(head + new + tail, in: lines) { return at + head.count..<at + head.count + new.count }
            }
            return nil
        }

        /// Runs of the new lines still in the file, in one place each and in their order. A run
        /// of nothing but brackets says nothing about where it's from.
        func survivors(in lines: [String]) -> [Range<Int>] {
            var found: [Range<Int>] = []
            var i = 0
            while i < new.count {
                var run: Range<Int>?
                var length = 1
                while i + length <= new.count {
                    let wanted = Array(new[i..<i + length])
                    guard let at = Self.places(of: wanted, in: lines).first(where: { $0 >= found.last?.upperBound ?? 0 }) else { break }
                    let telling = wanted.contains { $0.contains { $0.isLetter || $0.isNumber } }
                    if telling, only(wanted, in: lines) != nil { run = at..<at + length }
                    length += 1
                }
                if let run { found.append(run) }
                i += max(run?.count ?? 1, 1)
            }
            return found
        }

        private func only(_ wanted: [String], in lines: [String]) -> Int? {
            let places = Self.places(of: wanted, in: lines)
            return places.count == 1 ? places[0] : nil
        }

        private static func places(of wanted: [String], in lines: [String]) -> [Int] {
            guard let first = wanted.first, lines.count >= wanted.count else { return [] }
            return (0...(lines.count - wanted.count)).filter { lines[$0] == first && lines[$0..<$0 + wanted.count].elementsEqual(wanted) }
        }
    }

    private static func parts(of edit: ToolCall.Change) -> [Part] {
        let old = edit.old.isEmpty ? [] : edit.old.components(separatedBy: "\n")
        let new = edit.new.isEmpty ? [] : edit.new.components(separatedBy: "\n")
        return TextMerge.changes(from: old, to: new).map { hunk in
            Part(above: Array(old[..<hunk.start].suffix(3)), old: Array(old[hunk.start..<hunk.end]),
                 new: hunk.lines, below: Array(old[hunk.end...].prefix(3)))
        }
    }
}

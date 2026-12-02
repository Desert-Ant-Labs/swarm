import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Merges two edits of the same text, line by line.
enum TextMerge {
    /// `ours` with the changes `theirs` made to `base`, or nil when both changed the same lines.
    static func merge(base: String, ours: String, theirs: String) -> String? {
        if ours == base || theirs == ours { return theirs }
        if theirs == base { return ours }
        let b = base.components(separatedBy: "\n")
        let hunks = (changes(from: b, to: ours.components(separatedBy: "\n"))
                     + changes(from: b, to: theirs.components(separatedBy: "\n")))
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }

        var out: [String] = []
        var position = 0
        var last: Hunk?
        for hunk in hunks {
            if let last, hunk.start < position || hunk.start == last.start {
                if hunk == last { continue }
                return nil
            }
            out += b[position..<hunk.start]
            out += hunk.lines
            position = hunk.end
            last = hunk
        }
        out += b[position...]
        return out.joined(separator: "\n")
    }

    /// Lines `start..<end` of the base replaced by `lines`.
    private struct Hunk: Equatable {
        let start: Int
        let end: Int
        let lines: [String]
    }

    private static func changes(from base: [String], to new: [String]) -> [Hunk] {
        let diff = new.difference(from: base)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var hunks: [Hunk] = []
        var i = 0, j = 0
        while i < base.count || j < new.count {
            if i < base.count, j < new.count, !removed.contains(i), !inserted.contains(j) {
                i += 1; j += 1
                continue
            }
            let start = i, from = j
            while i < base.count, removed.contains(i) { i += 1 }
            while j < new.count, inserted.contains(j) { j += 1 }
            if i == start, j == from { break }
            hunks.append(Hunk(start: start, end: i, lines: Array(new[from..<j])))
        }
        return hunks
    }
}

extension NSTextStorage {
    /// Swaps in `text` by replacing only the part that differs, so the cursor and the scroll
    /// position stay where they were.
    func replaceChanged(with text: String) {
        let old = string as NSString, new = text as NSString
        var prefix = 0
        let limit = min(old.length, new.length)
        while prefix < limit, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        let range = NSRange(location: prefix, length: old.length - prefix - suffix)
        replaceCharacters(in: range, with: new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix)))
    }
}

import Foundation

/// A formatting command of the Markdown editor, from its bar, a shortcut or a menu.
enum MarkdownCommand: Hashable, Sendable {
    case bold, italic, strike, code, link
    /// 1 to 6, or 0 for body text.
    case heading(Int)
    case bullets, numbers, tasks, quote, codeBlock, divider
    case indent, outdent
    /// Ticks or clears the task on the cursor's line.
    case check
    case moveUp, moveDown
}

/// One change to the text: what goes in place of `range`, and the selection after it.
struct TextEdit: Equatable, Sendable {
    var range: NSRange
    var text: String
    var selection: NSRange
}

/// What the Markdown editor's commands and keys do to the text, apart from the editors so both
/// platforms share it. Each returns one edit, so one undo takes it back.
enum MarkdownEdits {
    // MARK: Commands

    static func edit(_ command: MarkdownCommand, in ns: NSString, selection: NSRange) -> TextEdit? {
        guard NSMaxRange(selection) <= ns.length else { return nil }
        switch command {
        case .bold: return inline(.bold, ns, selection)
        case .italic: return inline(.italic, ns, selection)
        case .strike: return inline(.strike, ns, selection)
        case .code: return inline(.code, ns, selection)
        case .link: return link(ns, selection)
        case .heading(let level): return heading(level, ns, selection)
        case .bullets: return list(.bullets, ns, selection)
        case .numbers: return list(.numbers, ns, selection)
        case .tasks: return list(.tasks, ns, selection)
        case .quote: return quote(ns, selection)
        case .codeBlock: return codeBlock(ns, selection)
        case .divider: return divider(ns, selection)
        case .indent: return indent(ns, selection)
        case .outdent: return outdent(ns, selection)
        case .check: return check(ns, selection)
        case .moveUp: return move(-1, ns, selection)
        case .moveDown: return move(1, ns, selection)
        }
    }

    /// The commands whose format the selection has, for the bar to light.
    static func active(in ns: NSString, selection: NSRange) -> Set<MarkdownCommand> {
        guard NSMaxRange(selection) <= ns.length else { return [] }
        var found: Set<MarkdownCommand> = []
        for style in Style.allCases where pair(style, ns, selection) != nil { found.insert(style.command) }
        if linkMatch(ns, selection) != nil { found.insert(.link) }
        let line = Line(ns, lines(ns, selection)[0])
        if line.level > 0 { found.insert(.heading(line.level)) }
        if let kind = line.list { found.insert(kind) }
        if line.isQuote { found.insert(.quote) }
        if insideFence(ns, selection.location) { found.insert(.codeBlock) }
        return found
    }

    // MARK: Inline marks

    enum Style: CaseIterable {
        case bold, italic, strike, code

        var mark: String { switch self { case .bold: "**"; case .italic: "*"; case .strike: "~~"; case .code: "`" } }
        var command: MarkdownCommand {
            switch self { case .bold: .bold; case .italic: .italic; case .strike: .strike; case .code: .code }
        }
        /// Marks before, the text between, and marks after, as the styler reads them.
        fileprivate var patterns: [NSRegularExpression] {
            switch self {
            case .bold: [ProseStyler.strongEmphasis, ProseStyler.strong]
            case .italic: [ProseStyler.strongEmphasis, ProseStyler.emphasis]
            case .strike: [ProseStyler.strike]
            case .code: [ProseStyler.codeSpan]
            }
        }
    }

    /// The marks around the selection that give it `style`: where each is.
    private static func pair(_ style: Style, _ ns: NSString, _ selection: NSRange) -> (open: NSRange, close: NSRange)? {
        let line = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        guard NSMaxRange(selection) <= NSMaxRange(line) else { return nil }
        for pattern in style.patterns {
            for m in pattern.matches(in: ns as String, range: line) {
                guard m.range.location <= selection.location, NSMaxRange(selection) <= NSMaxRange(m.range) else { continue }
                var open = m.range(at: 1), close = m.range(at: 3)
                // Bold and italic in one run of three: only this style's own marks go.
                if pattern === ProseStyler.strongEmphasis {
                    let length = style == .bold ? 2 : 1
                    open = NSRange(location: open.location, length: length)
                    close = NSRange(location: NSMaxRange(close) - length, length: length)
                }
                return (open, close)
            }
        }
        return nil
    }

    private static func inline(_ style: Style, _ ns: NSString, _ selection: NSRange) -> TextEdit? {
        if let marks = pair(style, ns, selection) {
            return splice([(marks.open, ""), (marks.close, "")], ns, selection)
        }
        let mark = style.mark, width = (mark as NSString).length
        var target = selection
        if selection.length == 0 {
            // Between the marks just put in: take them out again.
            let around = NSRange(location: selection.location - width, length: width * 2)
            if around.location >= 0, NSMaxRange(around) <= ns.length, ns.substring(with: around) == mark + mark {
                return TextEdit(range: around, text: "", selection: NSRange(location: around.location, length: 0))
            }
            guard let word = word(ns, at: selection.location) else {
                return TextEdit(range: selection, text: mark + mark, selection: NSRange(location: selection.location + width, length: 0))
            }
            target = word
        }
        // A style can't span lines, so each line of the selection takes its own marks, inside its list or quote mark.
        var parts: [(NSRange, String)] = []
        for lineRange in lines(ns, target) {
            let body = Line(ns, lineRange).body
            let part = trimmed(NSIntersectionRange(body, target), ns)
            guard part.length > 0 else { continue }
            parts.append((NSRange(location: part.location, length: 0), mark))
            parts.append((NSRange(location: NSMaxRange(part), length: 0), mark))
        }
        guard !parts.isEmpty else { return nil }
        var edit = splice(parts, ns, selection)
        // A cursor in a word stays in it, also at its end, where the closing marks go in.
        if selection.length == 0 { edit.selection = NSRange(location: selection.location + width, length: 0) }
        return edit
    }

    /// The word at the cursor, or nil between words.
    private static func word(_ ns: NSString, at location: Int) -> NSRange? {
        func isWord(_ i: Int) -> Bool {
            guard i >= 0, i < ns.length else { return false }
            let c = ns.character(at: i)
            if (0xD800...0xDFFF).contains(c) { return true }
            guard let s = Unicode.Scalar(c) else { return false }
            return CharacterSet.alphanumerics.contains(s) || s == "'" || s == "’"
        }
        var lo = location, hi = location
        while isWord(lo - 1) { lo -= 1 }
        while isWord(hi) { hi += 1 }
        return hi > lo ? NSRange(location: lo, length: hi - lo) : nil
    }

    private static func trimmed(_ r: NSRange, _ ns: NSString) -> NSRange {
        var lo = r.location, hi = NSMaxRange(r)
        func space(_ i: Int) -> Bool { Unicode.Scalar(ns.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
        while lo < hi, space(lo) { lo += 1 }
        while hi > lo, space(hi - 1) { hi -= 1 }
        return NSRange(location: lo, length: hi - lo)
    }

    // MARK: Links

    private static func linkMatch(_ ns: NSString, _ selection: NSRange) -> NSTextCheckingResult? {
        let line = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        return ProseStyler.link.matches(in: ns as String, range: line).first {
            $0.range.location <= selection.location && NSMaxRange(selection) <= NSMaxRange($0.range)
        }
    }

    private static func link(_ ns: NSString, _ selection: NSRange) -> TextEdit? {
        if let m = linkMatch(ns, selection) { return splice([(m.range(at: 1), ""), (m.range(at: 3), "")], ns, selection) }
        let target = selection.length > 0 ? trimmed(selection, ns) : (word(ns, at: selection.location) ?? selection)
        let label = ns.substring(with: target)
        guard !label.contains("\n") else { return nil }
        // The cursor goes to the part still missing: the address, or the words when there are none.
        let at = target.location + (label.isEmpty ? 1 : (label as NSString).length + 3)
        return TextEdit(range: target, text: "[\(label)]()", selection: NSRange(location: at, length: 0))
    }

    /// A pasted address over selected words makes them a link; nil pastes as usual.
    static func paste(_ pasted: String, in ns: NSString, selection: NSRange) -> TextEdit? {
        let address = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selection.length > 0, NSMaxRange(selection) <= ns.length,
              address.range(of: #"^(https?://|mailto:)\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil,
              linkMatch(ns, selection) == nil, pair(.code, ns, selection) == nil, !insideFence(ns, selection.location) else { return nil }
        let words = ns.substring(with: selection)
        guard !words.contains("\n"), words.range(of: #"^https?://\S+$"#, options: .regularExpression) == nil else { return nil }
        let text = "[\(words)](\(address))"
        return TextEdit(range: selection, text: text, selection: NSRange(location: selection.location + (text as NSString).length, length: 0))
    }

    /// A mark typed over selected words goes around them; typing it again makes `*` into `**`.
    static func wrap(_ typed: String, in ns: NSString, selection: NSRange) -> TextEdit? {
        let pairs = ["*": "*", "_": "_", "~": "~", "`": "`", "[": "]", "(": ")", "\"": "\""]
        guard let close = pairs[typed], selection.length > 0, NSMaxRange(selection) <= ns.length else { return nil }
        let words = ns.substring(with: selection)
        guard !words.contains("\n") else { return nil }
        return TextEdit(range: selection, text: typed + words + close, selection: NSRange(location: selection.location + 1, length: selection.length))
    }

    // MARK: Lines

    /// A line's parts: its indent, quote and list marks, and the text after them.
    struct Line {
        let range: NSRange
        /// The indent before a list mark.
        var indent = NSRange()
        /// Its `#` marks with the space after them.
        var hashes: NSRange?
        var level = 0
        /// Its list mark, with the task box and the space after.
        var marker: NSRange?
        var list: MarkdownCommand?
        var number: Int?
        var checked = false
        var box: NSRange?
        var quote: NSRange?
        /// The text, without the line break.
        var body: NSRange
        var isQuote: Bool { quote != nil }

        init(_ ns: NSString, _ range: NSRange) {
            self.range = range
            var end = NSMaxRange(range)
            while end > range.location, let s = Unicode.Scalar(ns.character(at: end - 1)), CharacterSet.newlines.contains(s) { end -= 1 }
            body = NSRange(location: range.location, length: end - range.location)
            indent = NSRange(location: range.location, length: 0)
            let str = ns as String
            if let q = ProseStyler.quote.firstMatch(in: str, range: body) {
                quote = q.range
                body = NSRange(location: NSMaxRange(q.range), length: end - NSMaxRange(q.range))
                indent = NSRange(location: body.location, length: 0)
            }
            if let h = Self.heading.firstMatch(in: str, range: body) {
                hashes = h.range
                level = h.range(at: 1).length
                body = NSRange(location: NSMaxRange(h.range), length: end - NSMaxRange(h.range))
            } else if let l = Self.item.firstMatch(in: str, range: body), ProseStyler.rule.firstMatch(in: str, range: body) == nil {
                indent = l.range(at: 1)
                marker = NSRange(location: l.range(at: 2).location, length: NSMaxRange(l.range) - l.range(at: 2).location)
                number = Int(ns.substring(with: l.range(at: 2)).dropLast())
                if l.range(at: 3).location != NSNotFound {
                    box = l.range(at: 3)
                    checked = ns.substring(with: l.range(at: 3)).lowercased() == "[x]"
                    list = .tasks
                } else {
                    list = number == nil ? .bullets : .numbers
                }
                body = NSRange(location: NSMaxRange(l.range), length: end - NSMaxRange(l.range))
            }
        }

        private static let heading = try! NSRegularExpression(pattern: #"\G[ \t]{0,3}(#{1,6})(?:[ \t]+|$)"#)
        private static let item = try! NSRegularExpression(pattern: #"\G([ \t]*)([-*+]|\d{1,9}[.)])(?:[ \t]+(\[[ xX]\]))?(?:[ \t]+|$)"#)
    }

    /// The lines a selection touches; one that ends at the start of a line leaves that line out.
    static func lines(_ ns: NSString, _ selection: NSRange) -> [NSRange] {
        var target = selection
        if target.length > 0, ns.character(at: NSMaxRange(target) - 1) == 10 { target.length -= 1 }
        let all = ns.lineRange(for: target)
        var out: [NSRange] = []
        var at = all.location
        while at < NSMaxRange(all) {
            let line = ns.lineRange(for: NSRange(location: at, length: 0))
            out.append(line)
            at = max(NSMaxRange(line), at + 1)
        }
        return out.isEmpty ? [all] : out
    }

    /// Changes the marks at the start of each line with words in it, or of the only line.
    private static func eachLine(_ ns: NSString, _ selection: NSRange, _ change: (Line, Int) -> [(NSRange, String)]) -> TextEdit? {
        let all = lines(ns, selection).map { Line(ns, $0) }
        let worded = all.filter { $0.body.length > 0 || $0.marker != nil || $0.hashes != nil }
        let parts = (worded.isEmpty ? [all[0]] : worded).enumerated().flatMap { change($1, $0) }
        return parts.isEmpty ? nil : splice(parts, ns, selection)
    }

    private static func heading(_ level: Int, _ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let same = lines(ns, selection).map { Line(ns, $0) }.filter { $0.body.length > 0 || $0.hashes != nil }.allSatisfy { $0.level == level }
        let hasText = lines(ns, selection).contains { let l = Line(ns, $0); return l.body.length > 0 || l.hashes != nil }
        let to = same && hasText ? 0 : level
        return eachLine(ns, selection) { line, _ in
            let marks = to == 0 ? "" : String(repeating: "#", count: to) + " "
            if let hashes = line.hashes { return [(hashes, marks)] }
            guard to > 0 else { return [] }
            // A list item turned into a heading loses its list mark.
            if let marker = line.marker { return [(NSUnionRange(line.indent, marker), marks)] }
            return [(NSRange(location: line.body.location, length: 0), marks)]
        }
    }

    private static func list(_ kind: MarkdownCommand, _ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let worded = lines(ns, selection).map { Line(ns, $0) }.filter { $0.body.length > 0 || $0.marker != nil }
        let removes = !worded.isEmpty && worded.allSatisfy { $0.list == kind }
        return eachLine(ns, selection) { line, index in
            let mark = switch kind { case .numbers: "\(index + 1). "; case .tasks: "- [ ] "; default: "- " }
            if let marker = line.marker { return [(marker, removes ? "" : mark)] }
            if let hashes = line.hashes { return [(hashes, mark)] }
            return [(NSRange(location: line.body.location, length: 0), mark)]
        }
    }

    private static func quote(_ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let all = lines(ns, selection).map { Line(ns, $0) }
        if all.contains(where: \.isQuote) {
            return splice(all.compactMap { $0.quote.map { ($0, "") } }, ns, selection)
        }
        // Blank lines between take the mark too, so the paragraphs stay one quote.
        return splice(all.map { (NSRange(location: $0.range.location, length: 0), "> ") }, ns, selection)
    }

    private static func codeBlock(_ ns: NSString, _ selection: NSRange) -> TextEdit? {
        if let fence = fence(ns, selection.location) {
            // Inside one: its fences go, the code stays as text.
            let first = ns.lineRange(for: NSRange(location: fence.location, length: 0))
            let last = ns.lineRange(for: NSRange(location: max(fence.location, NSMaxRange(fence) - 1), length: 0))
            guard last.location > first.location else { return nil }
            return splice([(first, ""), (last, "")], ns, selection)
        }
        let all = lines(ns, selection)
        let block = NSRange(location: all[0].location, length: NSMaxRange(all[all.count - 1]) - all[0].location)
        var code = ns.substring(with: block)
        let ended = code.hasSuffix("\n")
        if ended { code.removeLast() }
        let text = "```\n\(code)\n```" + (ended ? "\n" : "")
        let start = selection.location + 4
        return TextEdit(range: block, text: text, selection: NSRange(location: start, length: min(selection.length, (code as NSString).length)))
    }

    private static func divider(_ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let line = Line(ns, ns.lineRange(for: NSRange(location: NSMaxRange(selection), length: 0)))
        let end = NSMaxRange(line.body)
        // A blank line first: `---` right under text would make that text a heading.
        let text = (line.body.length > 0 || line.marker != nil ? "\n\n" : "") + "---\n\n"
        return TextEdit(range: NSRange(location: end, length: 0), text: text,
                        selection: NSRange(location: end + (text as NSString).length, length: 0))
    }

    private static func indent(_ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let all = lines(ns, selection).map { Line(ns, $0) }.filter { $0.marker != nil }
        guard !all.isEmpty else { return nil }
        // An item nests under one whose text starts at its mark: two spaces past "- ", three past "1. ".
        return splice(all.map { (NSRange(location: $0.indent.location, length: 0), String(repeating: " ", count: step($0))) }, ns, selection)
    }

    private static func step(_ line: Line) -> Int { line.number.map { "\($0). ".count } ?? 2 }

    private static func outdent(_ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let parts = lines(ns, selection).map { Line(ns, $0) }.compactMap { line -> (NSRange, String)? in
            guard line.indent.length > 0 else { return nil }
            let tab = ns.character(at: line.indent.location) == 9
            return (NSRange(location: line.indent.location, length: tab ? 1 : min(step(line), line.indent.length)), "")
        }
        return parts.isEmpty ? nil : splice(parts, ns, selection)
    }

    private static func check(_ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let boxes = lines(ns, selection).map { Line(ns, $0) }.filter { $0.box != nil }
        guard !boxes.isEmpty else { return nil }
        let to = boxes.allSatisfy(\.checked) ? "[ ]" : "[x]"
        return splice(boxes.map { ($0.box!, to) }, ns, selection)
    }

    /// Ticks or clears the box at `location`, for a tap on it, leaving the cursor where it was.
    static func toggleBox(at location: Int, in ns: NSString, selection: NSRange) -> TextEdit? {
        guard location >= 0, location <= ns.length, !insideFence(ns, location) else { return nil }
        let line = Line(ns, ns.lineRange(for: NSRange(location: location, length: 0)))
        guard let box = line.box, let marker = line.marker, location >= marker.location, location <= NSMaxRange(box) else { return nil }
        return TextEdit(range: box, text: line.checked ? "[ ]" : "[x]", selection: selection)
    }

    private static func move(_ by: Int, _ ns: NSString, _ selection: NSRange) -> TextEdit? {
        let all = lines(ns, selection)
        let block = NSRange(location: all[0].location, length: NSMaxRange(all[all.count - 1]) - all[0].location)
        func whole(_ s: String) -> (String, Bool) { s.hasSuffix("\n") ? (String(s.dropLast()), true) : (s, false) }
        if by < 0 {
            guard block.location > 0 else { return nil }
            let above = ns.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let (moved, ended) = whole(ns.substring(with: block)), (over, _) = whole(ns.substring(with: above))
            return TextEdit(range: NSUnionRange(above, block), text: moved + "\n" + over + (ended ? "\n" : ""),
                            selection: NSRange(location: selection.location - above.length, length: selection.length))
        }
        guard NSMaxRange(block) < ns.length else { return nil }
        let below = ns.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
        let (moved, _) = whole(ns.substring(with: block)), (under, ended) = whole(ns.substring(with: below))
        return TextEdit(range: NSUnionRange(block, below), text: under + "\n" + moved + (ended ? "\n" : ""),
                        selection: NSRange(location: selection.location + (under as NSString).length + 1, length: selection.length))
    }

    // MARK: Keys

    /// Return in a list or a quote starts the next item, and on an empty item ends the list. Nil
    /// breaks the line as usual.
    static func newline(in ns: NSString, selection: NSRange) -> TextEdit? {
        guard selection.length == 0, selection.location <= ns.length, !insideFence(ns, selection.location) else { return nil }
        let line = Line(ns, ns.lineRange(for: selection))
        guard line.marker != nil || line.isQuote, selection.location >= line.body.location else { return nil }
        if line.body.length == 0 {
            // An empty item: out one level, or out of the list.
            if line.marker != nil, line.indent.length > 0 { return outdent(ns, selection) }
            let mark = line.marker.map { NSUnionRange(line.indent, $0) } ?? line.quote!
            return TextEdit(range: mark, text: "", selection: NSRange(location: mark.location, length: 0))
        }
        let indent = (line.quote.map(ns.substring) ?? "") + ns.substring(with: line.indent)
        var next = ""
        if let marker = line.marker {
            let sign = ns.substring(with: NSRange(location: marker.location, length: 1))
            if let number = line.number {
                let after = ns.substring(with: marker).first { $0 == "." || $0 == ")" } ?? "."
                next = "\(number + 1)\(after) "
            } else {
                next = sign + " "
            }
            if line.box != nil { next += "[ ] " }
        }
        // The space the cursor stood before goes, so the new item starts with its text.
        var eaten = 0
        while selection.location + eaten < NSMaxRange(line.body), ns.character(at: selection.location + eaten) == 32 { eaten += 1 }
        let text = "\n" + indent + next
        var parts: [(NSRange, String)] = [(NSRange(location: selection.location, length: eaten), text)]
        if let number = line.number { parts += renumbered(after: line, from: number + 2, ns) }
        var edit = splice(parts, ns, selection)
        edit.selection = NSRange(location: selection.location + (text as NSString).length, length: 0)
        return edit
    }

    /// The numbers of the items after `line` at its level, counting on from `next`.
    private static func renumbered(after line: Line, from next: Int, _ ns: NSString) -> [(NSRange, String)] {
        var out: [(NSRange, String)] = []
        var next = next, at = NSMaxRange(line.range)
        while at < ns.length {
            let l = Line(ns, ns.lineRange(for: NSRange(location: at, length: 0)))
            guard l.marker != nil || l.indent.length > line.indent.length else { break }
            if l.indent.length < line.indent.length { break }
            if l.indent.length == line.indent.length {
                guard let number = l.number, let marker = l.marker else { break }
                let digits = NSRange(location: marker.location, length: "\(number)".count)
                // A list that doesn't count up, such as all ones, stays as it's written.
                guard number == next - 1 else { break }
                out.append((digits, "\(next)"))
                next += 1
            }
            at = NSMaxRange(l.range)
        }
        return out
    }

    /// Delete right after a list mark takes the whole mark; nil deletes as usual.
    static func backspace(in ns: NSString, selection: NSRange) -> TextEdit? {
        guard selection.length == 0, selection.location > 0, selection.location <= ns.length else { return nil }
        let line = Line(ns, ns.lineRange(for: selection))
        guard let marker = line.marker, selection.location == line.body.location, !insideFence(ns, selection.location) else { return nil }
        return TextEdit(range: marker, text: "", selection: NSRange(location: marker.location, length: 0))
    }

    // MARK: Fences

    private static func fence(_ ns: NSString, _ location: Int) -> NSRange? {
        ProseStyler.Blocks(ns).fences.first { $0.location < location && location < NSMaxRange($0) }
    }

    private static func insideFence(_ ns: NSString, _ location: Int) -> Bool { fence(ns, location) != nil }

    // MARK: Splicing

    /// Several changes as one edit, from the first to the last, with the selection kept on the
    /// words it was on: text put in at its edges stays outside it.
    static func splice(_ parts: [(NSRange, String)], _ ns: NSString, _ selection: NSRange) -> TextEdit {
        let sorted = parts.enumerated().sorted { ($0.element.0.location, $0.offset) < ($1.element.0.location, $1.offset) }.map(\.element)
        let lo = sorted[0].0.location, hi = sorted.map { NSMaxRange($0.0) }.max()!
        var out = "", at = lo
        for (range, text) in sorted {
            out += ns.substring(with: NSRange(location: at, length: range.location - at)) + text
            at = NSMaxRange(range)
        }
        out += ns.substring(with: NSRange(location: at, length: hi - at))

        func map(_ position: Int, isEnd: Bool) -> Int {
            var moved = position
            for (range, text) in sorted {
                let length = (text as NSString).length
                if NSMaxRange(range) < position || (NSMaxRange(range) == position && !(isEnd && range.length == 0)) {
                    moved += length - range.length
                } else if range.location < position {
                    moved -= position - range.location
                }
            }
            return moved
        }
        let start = map(selection.location, isEnd: false)
        let end = selection.length > 0 ? map(NSMaxRange(selection), isEnd: true) : start
        return TextEdit(range: NSRange(location: lo, length: hi - lo), text: out, selection: NSRange(location: start, length: max(0, end - start)))
    }
}

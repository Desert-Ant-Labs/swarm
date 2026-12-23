import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The look of a Markdown file being written: sizes and colors, shared by both editors.
struct ProseLook {
    /// The body's size, the preview's, so a file reads the same in Preview and Edit.
    var body: CGFloat
    var text: PlatformColor
    /// Marks shown on the line you're on, and asides like comments.
    var dim: PlatformColor
    var secondary: PlatformColor
    var link: PlatformColor
    /// Behind inline code and code blocks.
    var codeGround: PlatformColor

    /// Between lines of a paragraph, as the preview spaces them.
    var lineSpacing: CGFloat { (body * 0.36).rounded() }
    var font: PlatformFont { .systemFont(ofSize: body) }
    var mono: PlatformFont { Theme.monoUI(body * 0.88) }
}

/// Live-rendered Markdown for the file editor. The text stays the file's own Markdown, styled
/// the way the preview shows it: headings grow, emphasis, code and links take their look, and
/// the marks that make them (`#`, `**`, backticks, a link's address) fold away everywhere but
/// the paragraph you're in, so the page reads like its preview while every character stays
/// editable and the file round-trips exactly. Attributes only: the cursor and undo are untouched.
enum ProseStyler {
    /// Styles the paragraphs `range` touches, or the whole text, showing the marks in `active`.
    static func style(_ storage: NSTextStorage, range: NSRange? = nil, active: NSRange?, look: ProseLook) {
        let ns = storage.string as NSString
        guard ns.length > 0 else { return }
        let target = ns.paragraphRange(for: range ?? NSRange(location: 0, length: ns.length))
        let shown = active.map { ns.paragraphRange(for: $0) }
        let blocks = Blocks(ns)
        storage.beginEditing()
        defer { storage.endEditing() }
        var at = target.location
        while at < NSMaxRange(target) {
            let line = ns.paragraphRange(for: NSRange(location: at, length: 0))
            let isActive = shown.map { NSIntersectionRange($0, line).length > 0 || $0.location == line.location } ?? false
            styleLine(line, in: ns, storage, blocks: blocks, active: isActive, look: look)
            at = max(NSMaxRange(line), at + 1)
        }
    }

    /// The paragraphs to restyle after `old` became `new`, or nil for all of it: a fence or front
    /// matter opened or closed changes how everything after it reads.
    static func restyleRange(from old: String, to new: String) -> NSRange? {
        let before = old as NSString, after = new as NSString
        var changed = MarkdownHighlighter.changedRange(from: before, to: after)
        let removed = NSRange(location: changed.location, length: before.length - (after.length - changed.length))
        // A fence or front matter's line, typed or taken out, changes how everything after it reads.
        let lines = [after.paragraphRange(for: changed), before.paragraphRange(for: removed)]
        let touched: [String] = [after.substring(with: lines[0]), NSMaxRange(lines[1]) <= before.length ? before.substring(with: lines[1]) : ""]
        if touched.contains(where: { $0.contains("```") || $0.contains("~~~") || $0.hasPrefix("---") }) { return nil }
        if NSMaxRange(changed) < after.length { changed.length += 1 }
        return after.paragraphRange(for: changed)
    }

    // MARK: Blocks

    /// What spans more than a line: code fences and front matter.
    struct Blocks {
        let fences: [NSRange]
        let frontMatter: NSRange?

        init(_ ns: NSString) {
            fences = Self.fence.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)).map(\.range)
            frontMatter = Self.front.firstMatch(in: ns as String, range: NSRange(location: 0, length: ns.length))?.range
        }

        func inFence(_ r: NSRange) -> NSRange? {
            fences.first { NSIntersectionRange($0, r).length > 0 || ($0.location <= r.location && r.location < NSMaxRange($0)) }
        }

        static let fence = try! NSRegularExpression(
            pattern: #"^[ \t]{0,3}(```|~~~)[^\n]*(?:\n[\s\S]*?(?:^[ \t]{0,3}\1[ \t]*$)|[\s\S]*\z)"#,
            options: [.anchorsMatchLines])
        static let front = try! NSRegularExpression(pattern: #"\A---[ \t]*\n[\s\S]*?\n(?:---|\.\.\.)[ \t]*(?:\n|\z)"#)
    }

    // MARK: Lines

    private static func styleLine(_ line: NSRange, in ns: NSString, _ s: NSTextStorage, blocks: Blocks,
                                  active: Bool, look: ProseLook) {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = look.lineSpacing
        s.setAttributes([.font: look.font, .foregroundColor: look.text, .paragraphStyle: para], range: line)
        let text = ns.substring(with: line)

        // A blank line between paragraphs stands for the preview's paragraph spacing, a little
        // under a line, rather than a whole line of the body.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, blocks.inFence(line) == nil {
            let style = para.mutableCopy() as! NSMutableParagraphStyle
            style.lineSpacing = 0
            s.addAttributes([.font: PlatformFont.systemFont(ofSize: (look.body * 0.7).rounded()), .paragraphStyle: style], range: line)
            return
        }

        if let front = blocks.frontMatter, NSIntersectionRange(front, line).length > 0 {
            s.addAttributes([.font: Theme.monoUI(look.body * 0.82), .foregroundColor: look.secondary], range: line)
            return
        }
        if let fence = blocks.inFence(line) {
            let style = para.mutableCopy() as! NSMutableParagraphStyle
            style.lineSpacing = look.lineSpacing * 0.4
            s.addAttributes([.font: look.mono, .backgroundColor: look.codeGround, .paragraphStyle: style], range: line)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.location == fence.location || (NSMaxRange(line) >= NSMaxRange(fence) && (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~"))) {
                s.addAttribute(.foregroundColor, value: look.dim, range: line)
            }
            return
        }

        // A heading: its marks fold away, and it takes the preview's size and weight.
        if let m = heading.firstMatch(in: ns as String, range: line) {
            let level = m.range(at: 1).length
            let scale: [CGFloat] = [1.6, 1.3, 1.1, 1, 0.9, 0.85]
            let size = (look.body * scale[level - 1]).rounded()
            let style = para.mutableCopy() as! NSMutableParagraphStyle
            style.lineSpacing = look.lineSpacing * 0.3
            style.paragraphSpacingBefore = (look.body * [0.8, 0.9, 0.5, 0.4, 0.1, 0][level - 1]).rounded()
            s.addAttributes([.font: PlatformFont.systemFont(ofSize: size, weight: .semibold), .paragraphStyle: style,
                             .kern: size * (level == 1 ? -0.018 : level == 2 ? -0.01 : 0)], range: line)
            if level >= 5 { s.addAttribute(.foregroundColor, value: look.secondary, range: line) }
            mark(NSRange(location: m.range(at: 1).location, length: NSMaxRange(m.range(at: 2)) - m.range(at: 1).location),
                 s, active: active, look: look, size: size)
            inline(line, ns, s, active: active, look: look, size: size)
            return
        }

        if rule.firstMatch(in: ns as String, range: line) != nil {
            s.addAttribute(.foregroundColor, value: look.dim, range: line)
            return
        }
        if table.firstMatch(in: ns as String, range: line) != nil {
            s.addAttributes([.font: look.mono], range: line)
            for p in pipe.matches(in: ns as String, range: line) { s.addAttribute(.foregroundColor, value: look.dim, range: p.range) }
            inline(line, ns, s, active: active, look: look, size: look.body * 0.88)
            return
        }

        // A quote or a list: the mark stays, faint, and the lines after the first hang under the text.
        var body = line
        if let q = quote.firstMatch(in: ns as String, range: line) {
            s.addAttribute(.foregroundColor, value: look.dim, range: q.range)
            s.addAttribute(.foregroundColor, value: look.secondary, range: NSRange(location: NSMaxRange(q.range), length: NSMaxRange(line) - NSMaxRange(q.range)))
            hang(q.range, ns, s, para, look)
            body = NSRange(location: NSMaxRange(q.range), length: NSMaxRange(line) - NSMaxRange(q.range))
        }
        if let l = list.firstMatch(in: ns as String, range: body) {
            s.addAttribute(.foregroundColor, value: look.dim, range: l.range(at: 2))
            if l.range(at: 3).location != NSNotFound {
                let box = l.range(at: 3)
                s.addAttribute(.font, value: look.mono, range: box)
                s.addAttribute(.foregroundColor, value: look.dim, range: box)
                if ns.substring(with: box).lowercased().contains("x") {
                    let rest = NSRange(location: NSMaxRange(l.range), length: NSMaxRange(line) - NSMaxRange(l.range))
                    s.addAttributes([.foregroundColor: look.secondary, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: rest)
                }
            }
            // Set like the preview's list: the mark a little in, the text at a tab past it.
            let lead = NSRange(location: line.location, length: NSMaxRange(l.range) - line.location)
            let width = (ns.substring(with: lead) as NSString).size(withAttributes: [.font: look.font]).width
            let indent = (look.body * 0.35).rounded()
            let extra = max(0, (look.body * 1.4).rounded() - width)
            if extra > 0 { s.addAttribute(.kern, value: extra, range: NSRange(location: NSMaxRange(lead) - 1, length: 1)) }
            let style = para.mutableCopy() as! NSMutableParagraphStyle
            style.firstLineHeadIndent = indent
            style.headIndent = indent + (width + extra).rounded()
            s.addAttribute(.paragraphStyle, value: style, range: line)
        }
        inline(line, ns, s, active: active, look: look, size: look.body)
    }

    /// Indents the lines after a paragraph's first to where its text starts, past a list's or quote's mark.
    private static func hang(_ lead: NSRange, _ ns: NSString, _ s: NSTextStorage, _ para: NSMutableParagraphStyle, _ look: ProseLook) {
        let width = (ns.substring(with: lead) as NSString).size(withAttributes: [.font: look.font]).width
        let style = para.mutableCopy() as! NSMutableParagraphStyle
        style.headIndent = width.rounded()
        s.addAttribute(.paragraphStyle, value: style, range: ns.paragraphRange(for: lead))
    }

    // MARK: Inline

    private static func inline(_ line: NSRange, _ ns: NSString, _ s: NSTextStorage, active: Bool, look: ProseLook, size: CGFloat) {
        let str = ns as String
        var code: [NSRange] = []
        for m in codeSpan.matches(in: str, range: line) {
            code.append(m.range)
            s.addAttributes([.font: Theme.monoUI(size * 0.88), .backgroundColor: look.codeGround], range: m.range(at: 2))
            mark(m.range(at: 1), s, active: active, look: look, size: size)
            mark(m.range(at: 3), s, active: active, look: look, size: size)
        }
        func free(_ r: NSRange) -> Bool { !code.contains { NSIntersectionRange($0, r).length > 0 } }

        for m in comment.matches(in: str, range: line) where free(m.range) {
            s.addAttributes([.foregroundColor: look.dim, .font: PlatformFont.systemFont(ofSize: size * 0.85)], range: m.range)
        }
        for m in image.matches(in: str, range: line) where free(m.range) {
            s.addAttribute(.foregroundColor, value: look.dim, range: m.range)
        }
        for m in link.matches(in: str, range: line) where free(m.range) {
            s.addAttribute(.foregroundColor, value: look.link, range: m.range(at: 2))
            mark(m.range(at: 1), s, active: active, look: look, size: size)
            mark(m.range(at: 3), s, active: active, look: look, size: size)
        }
        for m in wiki.matches(in: str, range: line) where free(m.range) {
            s.addAttribute(.foregroundColor, value: look.link, range: m.range(at: 2))
            mark(m.range(at: 1), s, active: active, look: look, size: size)
            mark(m.range(at: 3), s, active: active, look: look, size: size)
        }
        for m in bare.matches(in: str, range: line) where free(m.range) {
            s.addAttribute(.foregroundColor, value: look.link, range: m.range)
        }
        for (regex, trait) in [(strong, Trait.bold), (emphasis, .italic), (strike, .strike)] {
            for m in regex.matches(in: str, range: line) where free(m.range) {
                let inner = m.range(at: 2)
                switch trait {
                case .bold: s.enumerateAttribute(.font, in: inner) { f, r, _ in
                    if let f = f as? PlatformFont { s.addAttribute(.font, value: traits(f, bold: true), range: r) } }
                case .italic: s.enumerateAttribute(.font, in: inner) { f, r, _ in
                    if let f = f as? PlatformFont { s.addAttribute(.font, value: traits(f, italic: true), range: r) } }
                case .strike: s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: inner)
                }
                mark(m.range(at: 1), s, active: active, look: look, size: size)
                mark(m.range(at: 3), s, active: active, look: look, size: size)
            }
        }
    }

    private enum Trait { case bold, italic, strike }

    /// A Markdown mark: faint on the paragraph you're in, folded to nothing elsewhere.
    private static func mark(_ r: NSRange, _ s: NSTextStorage, active: Bool, look: ProseLook, size: CGFloat) {
        guard r.location != NSNotFound, r.length > 0 else { return }
        if active {
            s.addAttributes([.foregroundColor: look.dim, .strikethroughStyle: 0], range: r)
        } else {
            s.addAttributes([.font: PlatformFont.systemFont(ofSize: 0.01), .foregroundColor: PlatformColor.clear,
                             .backgroundColor: PlatformColor.clear, .kern: 0], range: r)
        }
    }

    private static func traits(_ f: PlatformFont, bold: Bool = false, italic: Bool = false) -> PlatformFont {
        #if canImport(UIKit)
        var t = f.fontDescriptor.symbolicTraits
        if bold { t.insert(.traitBold) }
        if italic { t.insert(.traitItalic) }
        guard let d = f.fontDescriptor.withSymbolicTraits(t) else { return f }
        return UIFont(descriptor: d, size: f.pointSize)
        #else
        var out = f
        if bold { out = NSFontManager.shared.convert(out, toHaveTrait: .boldFontMask) }
        if italic { out = NSFontManager.shared.convert(out, toHaveTrait: .italicFontMask) }
        return out
        #endif
    }

    // MARK: Patterns

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) }
    private static let heading = re(#"^[ \t]{0,3}(#{1,6})([ \t]+|$)"#)
    private static let rule = re(#"^[ \t]{0,3}([-*_])([ \t]*\1){2,}[ \t]*$"#)
    private static let table = re(#"^[ \t]*\|.*\|[ \t]*$"#)
    private static let pipe = re(#"\||(?<=\|)[ \t]*:?-{3,}:?[ \t]*(?=\|)"#)
    private static let quote = re(#"^[ \t]{0,3}(>[ \t]?)+"#)
    private static let list = re(#"^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(\[[ xX]\][ \t]+)?"#)
    private static let codeSpan = re(#"(`+)(?!`)(.+?)(?<!`)(\1)(?!`)"#)
    private static let comment = re(#"<!--.*?-->"#)
    private static let image = re(#"!\[[^\]\n]*\]\([^)\n]*\)"#)
    private static let link = re(#"(?<!!)(\[)([^\]\n]+)(\]\([^)\n]*\))"#)
    private static let wiki = re(#"(\[\[)([^\]\n]+)(\]\])"#)
    private static let bare = re(#"(?<![(<\w])https?://[^\s)>\]]+"#)
    private static let strong = re(#"(\*\*|__)(?=\S)(.+?)(?<=\S)(\1)"#)
    private static let emphasis = re(#"(?<![*_\w])([*_])(?=[^\s*_])(.+?)(?<=[^\s*_])(\1)(?![*_\w])"#)
    private static let strike = re(#"(~~)(?=\S)(.+?)(?<=\S)(~~)"#)
}

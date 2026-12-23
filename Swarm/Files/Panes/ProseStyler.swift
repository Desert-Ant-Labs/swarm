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
    /// A quote's bar.
    var rule: PlatformColor
    /// A ticked box.
    var accent: PlatformColor

    /// Between lines of a paragraph, as the preview spaces them.
    var lineSpacing: CGFloat { (body * 0.36).rounded() }
    var font: PlatformFont { .systemFont(ofSize: body) }
    var mono: PlatformFont { Theme.monoUI(body * 0.88) }
}

extension NSAttributedString.Key {
    /// Draws a mark as something else, a `ProseShown`, while the text keeps its characters.
    static let proseShown = NSAttributedString.Key("swarm.proseShown")
    /// What's drawn behind a paragraph, a `ProseGround`.
    static let proseGround = NSAttributedString.Key("swarm.proseGround")
}

/// What a paragraph stands on: its part of a code block's box, or a quote's bar.
enum ProseGround {
    case codeTop(PlatformColor), code(PlatformColor), codeEnd(PlatformColor), quote(PlatformColor)
}

/// A paragraph that draws its ground across the column before its text.
private final class GroundFragment: NSTextLayoutFragment {
    var ground: ProseGround?

    /// The paragraph's box across the column, from the fragment's own corner.
    private var box: CGRect {
        let width = textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
        return CGRect(x: -layoutFragmentFrame.minX, y: 0, width: width, height: layoutFragmentFrame.height)
    }

    override var renderingSurfaceBounds: CGRect { super.renderingSurfaceBounds.union(box) }

    override func draw(at point: CGPoint, in context: CGContext) {
        let box = box.offsetBy(dx: point.x, dy: point.y)
        context.saveGState()
        switch ground {
        case .quote(let color):
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: box.minX, y: box.minY, width: 3, height: box.height))
        case .codeTop(let color): fill(box, color, top: true, bottom: false, context)
        case .code(let color): fill(box, color, top: false, bottom: false, context)
        case .codeEnd(let color): fill(box, color, top: false, bottom: true, context)
        case nil: break
        }
        context.restoreGState()
        super.draw(at: point, in: context)
    }

    /// Rounds only the block's outer corners, by drawing the others past the clip.
    private func fill(_ box: CGRect, _ color: PlatformColor, top: Bool, bottom: Bool, _ context: CGContext) {
        context.clip(to: box)
        let radius = Radius.s
        let shape = CGRect(x: box.minX, y: box.minY - (top ? 0 : radius), width: box.width,
                           height: box.height + (top ? 0 : radius) + (bottom ? 0 : radius))
        context.addPath(CGPath(roundedRect: shape, cornerWidth: min(radius, shape.width / 2), cornerHeight: min(radius, shape.height / 2), transform: nil))
        context.setFillColor(color.cgColor)
        context.fillPath()
    }
}

/// What stands in on screen for a list's marks: a bullet for `-`, a box for `[ ]`.
enum ProseShown {
    case bullet, unchecked, checked

    static func boxSize(_ font: PlatformFont) -> CGFloat { (font.pointSize * 0.95).rounded() }

    /// The characters shown in place of `text`, as many as it has, so the cursor still counts the file's.
    func string(for text: String, font: PlatformFont, color: PlatformColor) -> NSAttributedString {
        let length = (text as NSString).length
        guard self != .bullet else { return NSAttributedString(string: "•" + String(repeating: "\u{200B}", count: length - 1)) }
        let name = self == .checked ? "checkmark.square.fill" : "square"
        let attachment = NSTextAttachment()
        let side = Self.boxSize(font)
        #if canImport(UIKit)
        attachment.image = UIImage(systemName: name)?.withTintColor(color, renderingMode: .alwaysOriginal)
        #else
        attachment.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: self == .checked ? [Theme.platformColor(Theme.palette.onAccent), color] : [color]))
        #endif
        attachment.bounds = CGRect(x: 0, y: ((font.capHeight - side) / 2).rounded(), width: side, height: side)
        let shown = NSMutableAttributedString(attachment: attachment)
        shown.append(NSAttributedString(string: String(repeating: "\u{200B}", count: length - 1)))
        return shown
    }
}

/// Swaps the marks the styler gives a `proseShown` for what stands in for them, as each
/// paragraph is laid out. The storage, and so the file, never changes.
final class ProseDisplay: NSObject, NSTextContentStorageDelegate, NSTextLayoutManagerDelegate {
    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                           in element: NSTextElement) -> NSTextLayoutFragment {
        guard let line = (element as? NSTextParagraph)?.attributedString, line.length > 0,
              let ground = line.attribute(.proseGround, at: 0, effectiveRange: nil) as? ProseGround else {
            return NSTextLayoutFragment(textElement: element, range: element.elementRange)
        }
        let fragment = GroundFragment(textElement: element, range: element.elementRange)
        fragment.ground = ground
        return fragment
    }

    func textContentStorage(_ storage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard let text = storage.textStorage, NSMaxRange(range) <= text.length else { return nil }
        var marks: [(NSRange, ProseShown)] = []
        text.enumerateAttribute(.proseShown, in: range) { value, r, _ in
            if let shown = value as? ProseShown { marks.append((r, shown)) }
        }
        guard !marks.isEmpty else { return nil }
        let line = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        for (r, shown) in marks.reversed() {
            let at = NSRange(location: r.location - range.location, length: r.length)
            let attributes = line.attributes(at: at.location, effectiveRange: nil)
            let put = NSMutableAttributedString(attributedString: shown.string(
                for: (line.string as NSString).substring(with: at), font: attributes[.font] as? PlatformFont ?? .systemFont(ofSize: 16),
                color: attributes[.foregroundColor] as? PlatformColor ?? .gray))
            put.addAttributes(attributes, range: NSRange(location: 0, length: put.length))
            line.replaceCharacters(in: at, with: put)
        }
        return NSTextParagraph(attributedString: line)
    }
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
            styleLine(line, in: ns, storage, blocks: blocks, active: isActive, shown: shown, look: look)
            at = max(NSMaxRange(line), at + 1)
        }
    }

    /// Shows the marks where the cursor went and folds away the ones it left, a whole code block
    /// at a time. Returns the paragraph now shown.
    static func moveMarks(_ storage: NSTextStorage, from before: NSRange?, to selection: NSRange, look: ProseLook) -> NSRange? {
        let ns = storage.string as NSString
        guard NSMaxRange(selection) <= ns.length else { return before }
        let now = ns.paragraphRange(for: selection)
        guard now != before else { return before }
        let blocks = Blocks(ns)
        let left = before.flatMap { NSMaxRange($0) <= ns.length ? $0 : nil }
        for range in [left, now].compactMap({ $0 }) {
            style(storage, range: blocks.inFence(range).map { NSUnionRange($0, range) } ?? range, active: selection, look: look)
        }
        return now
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
                                  active: Bool, shown: NSRange?, look: ProseLook) {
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
            style.firstLineHeadIndent = Space.m
            style.headIndent = Space.m
            style.tailIndent = -Space.m
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let opens = line.location == fence.location
            let closes = !opens && NSMaxRange(line) >= NSMaxRange(fence) && (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~"))
            s.addAttributes([.font: look.mono, .paragraphStyle: style,
                             .proseGround: opens ? ProseGround.codeTop(look.codeGround) : closes ? .codeEnd(look.codeGround) : .code(look.codeGround)],
                            range: line)
            guard opens || closes else { return }
            style.minimumLineHeight = (look.body * 1.5).rounded()
            // Away from the block its fences are its padding, with the language's name left at the top.
            s.addAttributes([.foregroundColor: look.dim, .font: Theme.monoUI(look.body * 0.72)], range: line)
            if !(shown.map { NSIntersectionRange($0, fence).length > 0 || $0.location == fence.location } ?? false) {
                let marks = trimmed.prefix { $0 == "`" || $0 == "~" }.utf16.count
                let start = ns.range(of: trimmed, range: line).location
                if start != NSNotFound { s.addAttribute(.foregroundColor, value: PlatformColor.clear, range: NSRange(location: start, length: marks)) }
                if start != NSNotFound, opens { mark(NSRange(location: start, length: marks), s, active: false, look: look, size: look.body) }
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

        // A quote stands at a bar, its mark folded away, and a list's lines hang under its text.
        var body = line
        if let q = quote.firstMatch(in: ns as String, range: line) {
            s.addAttribute(.foregroundColor, value: look.dim, range: q.range)
            s.addAttribute(.proseGround, value: ProseGround.quote(look.rule), range: line)
            mark(q.range, s, active: active, look: look, size: look.body)
            let style = para.mutableCopy() as! NSMutableParagraphStyle
            style.firstLineHeadIndent = Space.l
            style.headIndent = Space.l
            s.addAttribute(.paragraphStyle, value: style, range: line)
            body = NSRange(location: NSMaxRange(q.range), length: NSMaxRange(line) - NSMaxRange(q.range))
        }
        if let l = list.firstMatch(in: ns as String, range: body) {
            s.addAttribute(.foregroundColor, value: look.secondary, range: l.range(at: 2))
            let bullet = !ns.substring(with: l.range(at: 2)).first!.isNumber
            func width(_ r: NSRange) -> CGFloat { (ns.substring(with: r) as NSString).size(withAttributes: [.font: look.font]).width }
            var lead = width(NSRange(location: l.range(at: 2).location, length: NSMaxRange(l.range) - l.range(at: 2).location))
            var tab = (look.body * 1.4).rounded()
            if l.range(at: 3).location != NSNotFound {
                // The box is drawn, and the bullet before it folds away.
                let box = NSRange(location: l.range(at: 3).location, length: 3)
                let done = ns.substring(with: box).lowercased().contains("x")
                s.addAttribute(.proseShown, value: done ? ProseShown.checked : .unchecked, range: box)
                s.addAttribute(.foregroundColor, value: done ? look.accent : look.dim, range: box)
                if bullet {
                    mark(NSRange(location: l.range(at: 2).location, length: box.location - l.range(at: 2).location), s,
                         active: false, look: look, size: look.body)
                    lead = ProseShown.boxSize(look.font) + width(NSRange(location: NSMaxRange(box), length: NSMaxRange(l.range) - NSMaxRange(box)))
                    tab = (look.body * 1.7).rounded()
                }
            }
            else if bullet {
                s.addAttribute(.proseShown, value: ProseShown.bullet, range: l.range(at: 2))
            }
            // Set like the preview's list: the mark a little in, the text at a tab past it, and each
            // space of a nested item's indent wide enough that two of them are a level.
            let nested = l.range(at: 1)
            let step = (look.body * 0.8).rounded()
            if nested.length > 0 {
                s.addAttribute(.kern, value: step - width(NSRange(location: nested.location, length: 1)), range: nested)
            }
            let extra = max(0, tab - lead)
            if extra > 0 { s.addAttribute(.kern, value: extra, range: NSRange(location: NSMaxRange(l.range) - 1, length: 1)) }
            let style = para.mutableCopy() as! NSMutableParagraphStyle
            let quoted = body.location > line.location ? Space.l : 0
            style.firstLineHeadIndent = quoted + (look.body * 0.35).rounded()
            style.headIndent = style.firstLineHeadIndent + CGFloat(nested.length) * step + (lead + extra).rounded()
            s.addAttribute(.paragraphStyle, value: style, range: line)
        }
        inline(line, ns, s, active: active, look: look, size: look.body)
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
        var triple: [NSRange] = []
        for (regex, trait) in [(strongEmphasis, Trait.both), (strong, .bold), (emphasis, .italic), (strike, .strike)] {
            for m in regex.matches(in: str, range: line) where free(m.range) && !triple.contains(m.range) {
                let inner = m.range(at: 2)
                switch trait {
                case .both:
                    triple.append(m.range)
                    s.enumerateAttribute(.font, in: inner) { f, r, _ in
                        if let f = f as? PlatformFont { s.addAttribute(.font, value: traits(f, bold: true, italic: true), range: r) } }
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

    private enum Trait { case both, bold, italic, strike }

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
    static let rule = re(#"^[ \t]{0,3}([-*_])([ \t]*\1){2,}[ \t]*$"#)
    private static let table = re(#"^[ \t]*\|.*\|[ \t]*$"#)
    private static let pipe = re(#"\||(?<=\|)[ \t]*:?-{3,}:?[ \t]*(?=\|)"#)
    static let quote = re(#"^[ \t]{0,3}(>[ \t]?)+"#)
    private static let list = re(#"^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(\[[ xX]\][ \t]+)?"#)
    static let codeSpan = re(#"(`+)(?!`)(.+?)(?<!`)(\1)(?!`)"#)
    private static let comment = re(#"<!--.*?-->"#)
    private static let image = re(#"!\[[^\]\n]*\]\([^)\n]*\)"#)
    static let link = re(#"(?<!!)(\[)([^\]\n]+)(\]\([^)\n]*\))"#)
    private static let wiki = re(#"(\[\[)([^\]\n]+)(\]\])"#)
    private static let bare = re(#"(?<![(<\w])https?://[^\s)>\]]+"#)
    static let strongEmphasis = re(#"(?<![*_])(\*\*\*|___)(?=\S)(.+?)(?<=\S)(\1)(?![*_])"#)
    static let strong = re(#"(\*\*|__)(?=\S)(.+?)(?<=\S)(\1)"#)
    static let emphasis = re(#"(?<![*_\w])([*_])(?=[^\s*_])(.+?)(?<=[^\s*_])(\1)(?![*_\w])"#)
    static let strike = re(#"(~~)(?=\S)(.+?)(?<=\S)(~~)"#)
}

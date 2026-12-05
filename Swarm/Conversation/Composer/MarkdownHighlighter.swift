import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Live markdown styling for the composer: the text stays plain markdown (what Claude reads)
/// with its formatting shown. Attributes only, so the cursor and undo are untouched.
enum MarkdownHighlighter {
    private static let rules: [(NSRegularExpression, Style)] = {
        func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) }
        return [
            (re(#"^#{1,6} .*$"#), .heading),
            (re(#"\*\*[^*\n]+\*\*"#), .bold),
            (re(#"(?<![*\w])\*[^*\n]+\*(?![*\w])|(?<![_\w])_[^_\n]+_(?![_\w])"#), .italic),
            (re(#"`[^`\n]+`"#), .code),
            (re(#"^\s*([-*+]|\d+\.) "#), .marker),
            (re(#"^> .*$"#), .quote),
        ]
    }()

    private enum Style { case heading, bold, italic, code, marker, quote }

    /// A fenced block and its info string, up to the closing fence or the end of the text.
    private static let fence = try! NSRegularExpression(
        pattern: #"^[ \t]*(```|~~~)[^\n]*(?:\n[\s\S]*?(?:^[ \t]*\1[ \t]*$)|[\s\S]*\z)"#,
        options: [.anchorsMatchLines])

    /// Past this many characters the text stays plain rather than slow typing.
    static let limit = 20_000

    /// Re-styles the text. Given the text as it was last styled, only the paragraphs the edit
    /// touched: restyling all of it on each keystroke relaid the whole text out, which slowed
    /// typing in a long draft.
    static func apply(to storage: NSTextStorage, font: PlatformFont, color: PlatformColor, dim: PlatformColor,
                      after previous: String? = nil) {
        let text = storage.string
        let full = NSRange(location: 0, length: storage.length)
        let range = previous.flatMap { restyleRange(from: $0, to: text) } ?? full
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.setAttributes([.font: font, .foregroundColor: color], range: range)
        guard storage.length < limit else { return }
        let size = font.pointSize
        for (regex, style) in rules {
            for match in regex.matches(in: text, range: range) {
                let r = match.range
                switch style {
                case .heading:
                    storage.addAttribute(.font, value: weighted(font, bold: true), range: r)
                    if let hashes = text.range(of: #"^#{1,6} "#, options: .regularExpression, range: Range(r, in: text)!) {
                        storage.addAttribute(.foregroundColor, value: dim, range: NSRange(hashes, in: text))
                    }
                case .bold:
                    storage.addAttribute(.font, value: weighted(font, bold: true), range: r)
                    dimMarkers(storage, r, 2, dim)
                case .italic:
                    storage.addAttribute(.font, value: italic(font), range: r)
                    dimMarkers(storage, r, 1, dim)
                case .code:
                    storage.addAttribute(.font, value: Theme.monoUI(size * 0.92), range: r)
                    storage.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.07), range: r)
                    dimMarkers(storage, r, 1, dim)
                case .marker:
                    storage.addAttribute(.foregroundColor, value: dim, range: r)
                case .quote:
                    storage.addAttribute(.foregroundColor, value: dim, range: NSRange(location: r.location, length: 1))
                }
            }
        }
        if hasFence(text) {
            styleFences(storage, text, font: font, color: color, dim: dim)
        }
    }

    /// The paragraphs to restyle after `old` became `new`, or nil for all of it. The inline rules
    /// never reach past a line, so the edited paragraphs are enough; a code fence can restyle
    /// everything after it, and past the limit the whole text turns plain, so those restyle it all.
    static func restyleRange(from old: String, to new: String) -> NSRange? {
        let before = old as NSString, after = new as NSString
        guard before.length < limit, after.length < limit, !hasFence(old), !hasFence(new) else { return nil }
        // With the character after the change, so a line break typed or deleted restyles the line it starts.
        var changed = changedRange(from: before, to: after)
        if NSMaxRange(changed) < after.length { changed.length += 1 }
        return after.paragraphRange(for: changed)
    }

    /// Where `new` differs from `old`, in `new`: what's left between their common start and end.
    static func changedRange(from old: NSString, to new: NSString) -> NSRange {
        let shorter = min(old.length, new.length)
        var start = 0
        while start < shorter, old.character(at: start) == new.character(at: start) { start += 1 }
        var end = 0
        while end < shorter - start, old.character(at: old.length - 1 - end) == new.character(at: new.length - 1 - end) { end += 1 }
        return NSRange(location: start, length: new.length - start - end)
    }

    private static func hasFence(_ text: String) -> Bool { text.contains("```") || text.contains("~~~") }

    /// Styles code blocks last, over everything inside them: mono on a faint ground, fences dimmed, no markdown.
    private static func styleFences(_ storage: NSTextStorage, _ text: String, font: PlatformFont,
                                    color: PlatformColor, dim: PlatformColor) {
        let ns = text as NSString
        for match in fence.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let r = match.range
            storage.setAttributes([.font: Theme.monoUI(font.pointSize * 0.92), .foregroundColor: color,
                                   .backgroundColor: color.withAlphaComponent(0.07)], range: r)
            let first = ns.lineRange(for: NSRange(location: r.location, length: 0))
            storage.addAttribute(.foregroundColor, value: dim, range: NSIntersectionRange(first, r))
            let lastStart = ns.lineRange(for: NSRange(location: max(r.location, NSMaxRange(r) - 1), length: 0))
            if lastStart.location > first.location,
               ns.substring(with: lastStart).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(ns.substring(with: match.range(at: 1))) {
                storage.addAttribute(.foregroundColor, value: dim, range: NSIntersectionRange(lastStart, r))
            }
        }
    }

    private static func dimMarkers(_ s: NSTextStorage, _ r: NSRange, _ n: Int, _ dim: PlatformColor) {
        guard r.length >= n * 2 else { return }
        s.addAttribute(.foregroundColor, value: dim, range: NSRange(location: r.location, length: n))
        s.addAttribute(.foregroundColor, value: dim, range: NSRange(location: r.location + r.length - n, length: n))
    }

    private static func weighted(_ f: PlatformFont, bold: Bool) -> PlatformFont {
        PlatformFont.systemFont(ofSize: f.pointSize, weight: bold ? .semibold : .regular)
    }

    private static func italic(_ f: PlatformFont) -> PlatformFont {
        #if canImport(UIKit)
        if let d = f.fontDescriptor.withSymbolicTraits(.traitItalic) { return UIFont(descriptor: d, size: f.pointSize) }
        return f
        #else
        return NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask)
        #endif
    }
}

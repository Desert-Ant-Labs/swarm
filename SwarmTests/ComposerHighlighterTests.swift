import Foundation
import Testing
import UIKit
@testable import Swarm

/// The composer restyles only the paragraphs an edit touched, and that has to look the same as
/// restyling all of it.
struct ComposerHighlighterTests {
    @Test func changedRangeOfAnInsertion() {
        let range = MarkdownHighlighter.changedRange(from: "hello world", to: "hello big world")
        #expect(range == NSRange(location: 6, length: 4))
    }

    @Test func changedRangeOfADeletionIsEmptyWhereItWas() {
        let range = MarkdownHighlighter.changedRange(from: "hello big world", to: "hello world")
        #expect(range == NSRange(location: 6, length: 0))
    }

    @Test func changedRangeOfRepeatedLettersStaysInBounds() {
        let range = MarkdownHighlighter.changedRange(from: "aaa", to: "aaaa")
        #expect(range.length == 1)
        #expect(NSMaxRange(range) <= 4)
    }

    @Test func restyleCoversOnlyTheEditedParagraph() {
        let old = "# Title\nsome **bold** text\nlast line"
        let new = "# Title\nsome **bold** texts\nlast line"
        let range = MarkdownHighlighter.restyleRange(from: old, to: new)
        #expect(range == (new as NSString).range(of: "some **bold** texts\n"))
    }

    @Test func aNewLineRestylesBothHalves() {
        let range = MarkdownHighlighter.restyleRange(from: "one two", to: "one\n two")
        #expect(range == NSRange(location: 0, length: 8))
    }

    @Test func aFenceRestylesEverything() {
        #expect(MarkdownHighlighter.restyleRange(from: "a\n``", to: "a\n```") == nil)
        #expect(MarkdownHighlighter.restyleRange(from: "a\n```", to: "a\n``") == nil)
    }

    @Test func pastTheLimitRestylesEverything() {
        let long = String(repeating: "x", count: MarkdownHighlighter.limit)
        #expect(MarkdownHighlighter.restyleRange(from: long, to: long + "y") == nil)
        #expect(MarkdownHighlighter.restyleRange(from: long, to: "y") == nil)
    }

    @Test(arguments: [
        ("# Plan\n- one\n**bold** and *it*\n", "# Plan\n- one\n**bold** and *it* `x`\n"),
        ("> quote\nplain", "> quote\n## plain"),
        ("1. first\n2. second", "1. first\n2. sec**o**nd"),
        ("**bold** text", "*bold** text"),
        ("one\ntwo\nthree", "one\nthree"),
        ("a - b", "a\n- b"),
        ("a\n- b", "a - b"),
    ])
    func editedStylingMatchesAFullRestyle(old: String, new: String) {
        // Typed as a keyboard would: only the changed characters replaced, the rest keeping their style.
        let edited = Self.styled(old)
        let removed = MarkdownHighlighter.changedRange(from: new as NSString, to: old as NSString)
        let typed = (new as NSString).substring(with: MarkdownHighlighter.changedRange(from: old as NSString, to: new as NSString))
        edited.replaceCharacters(in: removed, with: typed)
        #expect(edited.string == new)
        Self.style(edited, after: old)
        #expect(Self.attributes(edited) == Self.attributes(Self.styled(new)))
    }

    private static let font = UIFont.systemFont(ofSize: 17)

    private static func styled(_ text: String) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        style(storage, after: nil)
        return storage
    }

    private static func style(_ storage: NSTextStorage, after previous: String?) {
        MarkdownHighlighter.apply(to: storage, font: font, color: .label, dim: .tertiaryLabel, after: previous)
    }

    /// Each character's font, color and ground, as text so they compare.
    private static func attributes(_ storage: NSTextStorage) -> [String] {
        (0..<storage.length).map { i in
            let a = storage.attributes(at: i, effectiveRange: nil)
            let font = (a[.font] as? UIFont).map { "\($0.fontName) \($0.pointSize)" } ?? "-"
            return [font, describe(a[.foregroundColor]), describe(a[.backgroundColor])].joined(separator: "|")
        }
    }

    private static func describe(_ color: Any?) -> String {
        guard let color = color as? UIColor else { return "-" }
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        return resolved.cgColor.components?.map { String(format: "%.3f", $0) }.joined(separator: ",") ?? "?"
    }
}

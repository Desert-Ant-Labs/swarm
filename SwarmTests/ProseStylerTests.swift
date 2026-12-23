import Foundation
import Testing
import UIKit
@testable import Swarm

/// A Markdown file written in the editor reads like its preview: marks fold away except in the
/// paragraph with the cursor, and the text itself never changes.
@MainActor
struct ProseStylerTests {
    let look = ProseLook(body: 16, text: .label, dim: .tertiaryLabel, secondary: .secondaryLabel,
                         link: .link, codeGround: .systemGray6, rule: .separator, accent: .tintColor)

    func styled(_ text: String, active: NSRange? = nil) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        ProseStyler.style(storage, active: active, look: look)
        return storage
    }

    func font(_ s: NSTextStorage, at i: Int) -> UIFont { s.attribute(.font, at: i, effectiveRange: nil) as! UIFont }
    func color(_ s: NSTextStorage, at i: Int) -> UIColor? { s.attribute(.foregroundColor, at: i, effectiveRange: nil) as? UIColor }
    func hidden(_ s: NSTextStorage, at i: Int) -> Bool { font(s, at: i).pointSize < 1 }

    @Test func aHeadingGrowsAndItsMarksFoldAway() {
        let s = styled("# Title\n\nBody")
        #expect(hidden(s, at: 0) && hidden(s, at: 1))
        #expect(font(s, at: 2).pointSize == 26)
        #expect(font(s, at: 9).pointSize == 16)
        #expect(s.string == "# Title\n\nBody")
    }

    @Test func theParagraphWithTheCursorShowsItsMarks() {
        let text = "Some **bold** words\n\nAnd *more*"
        let away = styled(text, active: NSRange(location: text.count - 1, length: 0))
        #expect(hidden(away, at: 5))
        #expect(!hidden(away, at: text.count - 2), "the cursor's paragraph keeps its marks")
        let here = styled(text, active: NSRange(location: 2, length: 0))
        #expect(!hidden(here, at: 5))
        #expect(color(here, at: 5) == look.dim)
        #expect(font(here, at: 8).fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    @Test func aLinkShowsItsTextInTheLinkColorAndHidesItsAddress() {
        let s = styled("See [the docs](https://example.com) now")
        #expect(hidden(s, at: 4))
        #expect(color(s, at: 6) == look.link)
        #expect(hidden(s, at: 15))
        #expect(!hidden(s, at: 36))
    }

    @Test func codeKeepsItsMarksOutOfEmphasis() {
        let s = styled("Run `a*b*c` here")
        #expect(font(s, at: 6).fontName == Theme.monoUI(14.08).fontName)
        #expect(!font(s, at: 7).fontDescriptor.symbolicTraits.contains(.traitItalic))
    }

    @Test func aFencedBlockIsCodeAndNothingInsideItIsMarkdown() {
        let s = styled("Intro\n\n```\n# not a heading\n```\n\nAfter")
        let inside = ("Intro\n\n```\n" as NSString).length
        #expect(!hidden(s, at: inside))
        #expect(font(s, at: inside + 2).pointSize < 16)
        #expect(font(s, at: (s.string as NSString).length - 1).pointSize == 16)
    }

    @Test func aKeystrokeRestylesItsParagraphAndAFenceRestylesAll() {
        #expect(ProseStyler.restyleRange(from: "One\n\nTwo", to: "One\n\nTwo!") == NSRange(location: 5, length: 4))
        #expect(ProseStyler.restyleRange(from: "One\n\nTwo", to: "One\n\n```Two") == nil)
    }

    @Test func restylingAParagraphMatchesRestylingAll() {
        let before = "# Head\n\nA *word* and [a link](x).\n\n- item"
        let after = "# Head\n\nA *word* and [a link](x) more.\n\n- item"
        let part = styled(before)
        part.replaceCharacters(in: NSRange(location: ("# Head\n\nA *word* and [a link](x)" as NSString).length, length: 0), with: " more")
        ProseStyler.style(part, range: ProseStyler.restyleRange(from: before, to: after), active: nil, look: look)
        let whole = styled(after)
        #expect(part.isEqual(to: whole))
    }
}

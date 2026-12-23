import Foundation
import Testing
@testable import Swarm

/// The Markdown editor's commands and keys. `|` marks the cursor, or both ends of a selection.
struct MarkdownEditsTests {
    private func parse(_ s: String) -> (NSString, NSRange) {
        let parts = s.components(separatedBy: "|")
        let at = (parts[0] as NSString).length
        return (parts.joined() as NSString, NSRange(location: at, length: parts.count == 3 ? (parts[1] as NSString).length : 0))
    }

    private func show(_ ns: NSString, _ edit: TextEdit?) -> String? {
        guard let edit else { return nil }
        let out = NSMutableString(string: ns.replacingCharacters(in: edit.range, with: edit.text))
        out.insert("|", at: NSMaxRange(edit.selection))
        if edit.selection.length > 0 { out.insert("|", at: edit.selection.location) }
        return out as String
    }

    private func run(_ command: MarkdownCommand, _ s: String) -> String? {
        let (ns, sel) = parse(s)
        return show(ns, MarkdownEdits.edit(command, in: ns, selection: sel))
    }

    private func enter(_ s: String) -> String? {
        let (ns, sel) = parse(s)
        return show(ns, MarkdownEdits.newline(in: ns, selection: sel))
    }

    @Test(arguments: [
        ("a |word| b", "a **|word|** b"), ("a **|word|** b", "a |word| b"), ("a |**word**| b", "a |word| b"),
        ("a wo|rd b", "a **wo|rd** b"), ("a **wo|rd** b", "a wo|rd b"), ("a word| b", "a **word|** b"),
        ("a | b", "a **|** b"), ("a **|** b", "a | b"), ("a | word |b", "a | **word** |b"),
        ("- |one\n- two|", "- **|one**\n- **two|**"), ("***|x|***", "*|x|*"),
    ]) func bold(from: String, to: String) { #expect(run(.bold, from) == to) }

    @Test(arguments: [("|word|", "*|word|*"), ("*|word|*", "|word|"), ("**|word|**", "***|word|***"), ("***|word|***", "**|word|**")])
    func italic(from: String, to: String) { #expect(run(.italic, from) == to) }

    @Test func otherInlineMarks() {
        #expect(run(.strike, "|old|") == "~~|old|~~" && run(.strike, "~~o|ld~~") == "o|ld")
        #expect(run(.code, "run |ls|") == "run `|ls|`" && run(.code, "run `l|s`") == "run l|s")
    }

    @Test func links() {
        #expect(run(.link, "see |docs| here") == "see [docs](|) here")
        #expect(run(.link, "see do|cs") == "see [docs](|)" && run(.link, "see |") == "see [|]()")
        #expect(run(.link, "see [do|cs](https://x.y) here") == "see do|cs here")
        let (ns, sel) = parse("see |docs| here")
        #expect(show(ns, MarkdownEdits.paste("https://x.y\n", in: ns, selection: sel)) == "see [docs](https://x.y)| here")
        #expect(MarkdownEdits.paste("not a link", in: ns, selection: sel) == nil)
        #expect(MarkdownEdits.paste("https://x.y", in: ns, selection: NSRange(location: 0, length: 0)) == nil)
    }

    @Test func aMarkTypedOverWordsGoesAroundThem() {
        let (ns, sel) = parse("a |b c| d")
        #expect(show(ns, MarkdownEdits.wrap("*", in: ns, selection: sel)) == "a *|b c|* d")
        #expect(show(ns, MarkdownEdits.wrap("[", in: ns, selection: sel)) == "a [|b c|] d")
        #expect(MarkdownEdits.wrap("x", in: ns, selection: sel) == nil)
    }

    @Test(arguments: [
        ("Ti|tle", 1, "# Ti|tle"), ("# Ti|tle", 2, "## Ti|tle"), ("## Ti|tle", 2, "Ti|tle"), ("## Ti|tle", 0, "Ti|tle"),
        ("- it|em", 1, "# it|em"), ("|", 2, "## |"),
    ]) func headings(from: String, level: Int, to: String) { #expect(run(.heading(level), from) == to) }

    @Test(arguments: [
        ("on|e", "- on|e"), ("- on|e", "on|e"), ("1. on|e", "- on|e"), ("|", "- |"), ("|one\n\ntwo|", "- |one\n\n- two|"),
    ]) func bullets(from: String, to: String) { #expect(run(.bullets, from) == to) }

    @Test func numbersAndTasks() {
        #expect(run(.numbers, "|a\nb\nc|") == "1. |a\n2. b\n3. c|")
        #expect(run(.tasks, "- a|") == "- [ ] a|" && run(.tasks, "- [x] a|") == "a|")
        #expect(run(.check, "- [ ] a|") == "- [x] a|" && run(.check, "- [x] a|") == "- [ ] a|" && run(.check, "a|") == nil)
    }

    @Test func quotesAndCode() {
        #expect(run(.quote, "|a\n\nb|") == "> |a\n> \n> b|" && run(.quote, "> a|") == "a|")
        #expect(run(.codeBlock, "|let a|\nnext") == "```\n|let a|\n```\nnext")
        #expect(run(.codeBlock, "```\nle|t a\n```\nnext") == "le|t a\nnext")
        #expect(run(.divider, "text|\nmore") == "text\n\n---\n\n|\nmore")
    }

    @Test func indenting() {
        #expect(run(.indent, "- a\n- b|") == "- a\n  - b|" && run(.outdent, "- a\n  - b|") == "- a\n- b|")
        #expect(run(.indent, "1. a\n2. b|") == "1. a\n   2. b|")
        #expect(run(.indent, "plain|") == nil && run(.outdent, "- a|") == nil)
    }

    @Test func movingLines() {
        #expect(run(.moveUp, "a\nb|\nc") == "b|\na\nc" && run(.moveDown, "a|\nb") == "b\na|")
        #expect(run(.moveUp, "a|\nb") == nil && run(.moveDown, "a\nb|") == nil)
    }

    @Test(arguments: [
        ("- one|", "- one\n- |"), ("* one|", "* one\n* |"), ("  - one|", "  - one\n  - |"), ("- [x] done|", "- [x] done\n- [ ] |"),
        ("1. one|\n2. two\n3. three", "1. one\n2. |\n3. two\n4. three"), ("1. a|\n1. b", "1. a\n2. |\n1. b"), ("9) nine|", "9) nine\n10) |"),
        ("- one| two", "- one\n- |two"), ("- one\n- |", "- one\n|"), ("- one\n  - |", "- one\n- |"), ("> said|", "> said\n> |"), ("> |", "|"),
    ]) func returnContinuesAList(from: String, to: String) { #expect(enter(from) == to) }

    @Test func returnElsewhereBreaksTheLine() {
        #expect(enter("plain|") == nil && enter("|- one") == nil && enter("```\n- one|\n```") == nil && enter("---|") == nil)
    }

    @Test func deleteAfterAListMarkTakesTheMark() {
        let (ns, sel) = parse("- |one")
        #expect(show(ns, MarkdownEdits.backspace(in: ns, selection: sel)) == "|one")
        let (task, at) = parse("- [ ] |one")
        #expect(show(task, MarkdownEdits.backspace(in: task, selection: at)) == "|one")
        let (inside, there) = parse("- o|ne")
        #expect(MarkdownEdits.backspace(in: inside, selection: there) == nil)
    }

    @Test func aTapOnABoxTicksIt() {
        let ns = "Text\n- [ ] one\n- [x] two" as NSString, cursor = NSRange(location: 1, length: 0)
        func tap(_ at: Int) -> String? {
            MarkdownEdits.toggleBox(at: at, in: ns, selection: cursor).map { ns.replacingCharacters(in: $0.range, with: $0.text) }
        }
        #expect(tap(8) == "Text\n- [x] one\n- [x] two" && tap(20) == "Text\n- [ ] one\n- [ ] two".replacingOccurrences(of: "[ ] two", with: "[ ] two"))
        #expect(tap(2) == nil && tap(12) == nil)
    }

    @Test func theBarLightsWhatTheSelectionHas() {
        func active(_ s: String) -> Set<MarkdownCommand> { let (ns, sel) = parse(s); return MarkdownEdits.active(in: ns, selection: sel) }
        #expect(active("## A **bo|ld** one") == [.heading(2), .bold])
        #expect(active("- [ ] ***x|y***") == [.tasks, .bold, .italic])
        #expect(active("> a [li|nk](u)") == [.quote, .link])
        #expect(active("```\nco|de\n```") == [.codeBlock] && active("plain|") == [])
    }

    @Test func surrogatesCountAsTheyDoInTheEditor() {
        #expect(run(.bold, "🐜 |ant|") == "🐜 **|ant|**" && enter("- 🐜|") == "- 🐜\n- |")
    }
}

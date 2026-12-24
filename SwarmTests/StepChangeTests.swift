import Foundation
import Testing
@testable import Swarm

/// A file opened from a step in the chat shows what that step changed, wherever it is by now.
struct StepChangeTests {
    private func find(_ edits: [(String, String)], in text: String) -> HostChange? {
        StepChange.find(edits.map { .init(old: $0.0, new: $0.1) }, in: text, by: "Claude")
    }

    @Test func theLinesAreFoundWhereTheyAreNow() {
        let change = find([("b", "B1\nB2")], in: "new line above\na\nB1\nB2\nc")
        #expect(change?.before == "new line above\na\nb\nc" && change?.lines(in: change!.after) == [3...4] && change?.firstLine(in: change!.after) == 3)
        #expect(change?.summary(by: nil, on: "mini") == "Claude changed 2 lines")
        // Part of a line, as Claude's edits may be.
        #expect(find([("light", "system")], in: "let theme = \"system\"\nend")?.before == "let theme = \"light\"\nend")
    }

    @Test func severalEditsComeOutInOrder() {
        // The second changed what the first wrote.
        #expect(find([("one", "two"), ("two", "three")], in: "a\nthree\nb")?.before == "a\none\nb")
    }

    @Test func onlyWhatIsStillThereIsPointedOut() {
        let edit = ("a\nb\nc\nd\ne", "a\nB\nc\nD\ne")
        let change = find([edit], in: "a\nB\nc\nD again\ne")
        #expect(change?.before == "a\nb\nc\nD again\ne")
        #expect(change?.canUndo == true)
        // One of three lines written together was edited since: the others show, without Undo.
        let block = find([("x", "one\n  }\ntwo\nthree")], in: "top\none\n  }\ntwo, edited\nthree\n  }\nend")
        #expect(block?.lines(in: block!.after) == [2...3, 5...5] && block?.canUndo == false)
        #expect(find([edit], in: "nothing of it left") == nil)
        #expect(find([edit], in: edit.0) == nil)
    }

    @Test func linesTakenOutLeadToWhereTheyWere() {
        let change = find([("a\ngone\nb", "a\nb")], in: "top\na\nb\nend")
        #expect(change?.before == "top\na\ngone\nb\nend" && change?.added == 0 && change?.firstLine(in: change!.after) == 3)
        // Edited around since, both lines beside it have to be there.
        #expect(find([("a\ngone\nb\nc", "a\nb\nC")], in: "top\na\nother\nb\nc") == nil)
    }

    @Test func nothingIsGuessed() {
        // In two places, a file the step wrote whole, and one too long to have been kept whole.
        #expect(find([("x", "same")], in: "same\nother\nsame") == nil)
        #expect(find([("", "all\nof it")], in: "all\nof it\n") == nil)
        let long = String(repeating: "x", count: StepChange.longest)
        #expect(find([("a", long)], in: long + "tail") == nil)
    }

    @Test func aLinkCarriesItsStep() throws {
        let url = try #require(FileLinks.url("/a b/c?.md", step: "toolu_01:x"))
        #expect(FileLinks.path(of: url) == "/a b/c?.md" && FileLinks.step(of: url) == "toolu_01:x")
        #expect(FileLinks.step(of: try #require(FileLinks.url("a.md"))) == nil)
    }

    @MainActor @Test func theDocumentPointsItOutAndUndoesIt() async {
        let doc = RemoteDocument.shared(host: Host(name: "step-change-test", address: ""), path: "/tmp/a.swift")
        doc.demoLoaded("a\nB\nc")
        await doc.pointOut([.init(old: "b", new: "B")], by: "Claude")
        #expect(doc.newChange?.by == "Claude" && doc.goTo == 2)
        #expect(doc.takeOut() && doc.text == "a\nb\nc")
    }
}

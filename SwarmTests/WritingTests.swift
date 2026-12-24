import Foundation
import Testing
@testable import Swarm

/// What the editor knows about a file being written: its counts, its outline, a chat's change
/// to it, and the locks that follow your own edits.
struct WritingTests {
    @Test func wordsAreCountedAsRead() {
        let text = "---\ntitle: Post\n---\n# Two words\n\n- [ ] A **bold** [link here](https://example.com/a/b)\n<!-- not this -->\n```swift\nlet a\n```\n"
        let stats = TextStats(markdown: text)
        #expect(stats.words == 2 + 4 + 2)
        #expect(stats.label() == "8 words" && stats.label(selected: 3) == "3 of 8 words" && TextStats(markdown: "one").label() == "1 word")
        #expect(TextStats(markdown: String(repeating: "word ", count: 714)).minutes == 3)
    }

    @Test func headingsMakeTheOutline() {
        let text = "---\na: b\n---\n# One\ntext\n```\n# not this\n```\n## Two **bold**\n#nor this\n"
        let found = MarkdownBlocks.headings(in: text)
        #expect(found.map(\.line) == [4, 9] && found.map(\.level) == [1, 2] && found.map(\.title) == ["One", "Two bold"])
    }

    @Test func aChatsChangeNamesItsLines() {
        let change = HostChange(before: "a\nb\nc", after: "a\nB\nnew\nc")
        #expect(change.lines(in: "a\nB\nnew\nc") == [2...3])
        // Lines you add after it aren't the chat's, and its lines move with the text.
        #expect(change.lines(in: "mine\na\nB\nnew\nc") == [3...4])
        #expect(change.summary(by: "Claude", on: "mini") == "Claude changed 2 lines")
        #expect(HostChange(before: "a", after: "a\nb").summary(by: nil, on: "mini") == "1 line added on mini")
        #expect(HostChange(before: "a\nb\nc", after: "a").summary(by: "Claude", on: "mini") == "Claude removed 2 lines")
    }

    @Test func undoingAChatsChangeKeepsWhatYouTyped() {
        let change = HostChange(before: "one\ntwo\nthree\nfour\nfive", after: "one\nTWO\nthree\nfour\nfive")
        #expect(TextMerge.merge(base: change.after, ours: "one\nTWO\nthree\nfour\nfive, mine", theirs: change.before) == "one\ntwo\nthree\nfour\nfive, mine")
        #expect(TextMerge.merge(base: change.after, ours: "one\nTWO mine\nthree\nfour\nfive", theirs: change.before) == nil)
    }

    /// Hidden once seen, by itself or with its button, and still there to undo. The next change
    /// is pointed out on its own.
    @MainActor @Test func aSeenChangeStopsShowingAndCanStillBeUndone() {
        let doc = RemoteDocument.shared(host: Host(name: "seen-change-test", address: ""), path: "/tmp/a.md")
        doc.text = "a\nb"
        doc.demoHostChange { $0 + "\nc" }
        #expect(doc.newChange == doc.hostChange && doc.newChange != nil)
        doc.markNewsSeen()
        #expect(doc.newChange == nil && doc.hostChange?.before == "a\nb")
        doc.demoHostChange { $0 + "\nd" }
        #expect(doc.newChange?.before == "a\nb\nc")
    }

    /// Undo needs no question first: Redo puts the change back, with what was typed meanwhile.
    @MainActor @Test func anUndoneChangeCanBePutBack() async {
        let doc = RemoteDocument.shared(host: Host(name: "redo-change-test", address: ""), path: "/tmp/a.md")
        doc.text = "one\ntwo\nthree\nfour"
        doc.demoHostChange { $0.replacingOccurrences(of: "one", with: "ONE") }
        guard let change = doc.hostChange else { Issue.record("no change"); return }
        #expect(doc.takeOut() && doc.text == "one\ntwo\nthree\nfour" && doc.news == .undone(change))
        doc.text += ", mine"
        #expect(doc.putBack() && doc.text == "ONE\ntwo\nthree\nfour, mine" && doc.news == .changed(change))
        // Typing over the lines leaves nothing to put back or take out.
        doc.text = "ONE mine\ntwo\nthree\nfour"
        #expect(!doc.takeOut())
    }

    private func lock(_ text: String, at start: Int) -> LineLock {
        LineLock(id: "lock_A", path: "a.md", start: start, end: start + text.components(separatedBy: "\n").count - 1, label: nil,
                 anchor: "", inline: false, text: text)
    }

    @Test func aLockFollowsYourOwnEdit() throws {
        let old = ["# T", "", "Locked one.", "Locked two.", "", "After"]
        func carried(_ new: [String]) -> LineLock? { LineLocks.carried(lock("Locked one.\nLocked two.", at: 3), from: old, to: new) }
        // Moved by lines above: the same text, further down.
        #expect(carried(["# T", "", "New", "", "Locked one.", "Locked two.", "", "After"]).map { [$0.start, $0.end] } == [5, 6])
        // Changed: the lock holds the new words.
        let changed = try #require(carried(["# T", "", "Locked 1.", "Locked two.", "Three", "", "After"]))
        #expect(changed.start == 3 && changed.end == 5 && changed.text == "Locked 1.\nLocked two.\nThree" && changed.anchor == "Locked 1.")
        // Rewritten whole.
        #expect(carried(["# T", "", "All new.", "", "After"]).map { $0.text } == "All new.")
        // Deleted: gone, and the lock isn't put on what's next to it.
        #expect(carried(["# T", "", "After"]) == nil)
    }

    @Test func aLockWhoseTextIsAlreadyGoneIsLeftAlone() {
        let stale = lock("Not in the file", at: 1)
        #expect(LineLocks.carried(stale, from: ["a", "b"], to: ["A", "b"]) == stale)
    }

    @Test @MainActor func theSelectionsLinesAreCountedFromOne() {
        let ns = "a\nbb\nccc" as NSString
        #expect(EditorController.lines(of: NSRange(location: 2, length: 0), in: ns) == 2...2)
        #expect(EditorController.lines(of: NSRange(location: 0, length: 5), in: ns) == 1...2)
        #expect(EditorController.lines(of: NSRange(location: 0, length: 6), in: ns) == 1...3)
    }
}

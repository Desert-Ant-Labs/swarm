import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Swarm

/// The slash-command list's arrow keys, and the composer's draft rules.
struct ComposerTests {
    private static let commands = ["clear", "compact", "config", "context"]
        .map { ComposerSuggestion(SlashCommand(name: $0, detail: "")) }

    @Test func firstMatchIsHighlighted() {
        var picker = SuggestionPicker()
        picker.update(Self.commands)
        #expect(picker.highlighted?.title == "/clear")
    }

    @Test func arrowsWrapAtTheEnds() {
        var picker = SuggestionPicker()
        picker.update(Self.commands)
        picker.move(.up)
        #expect(picker.highlighted?.title == "/context")
        picker.move(.down)
        #expect(picker.highlighted?.title == "/clear")
    }

    @Test func newMatchesStartAtTheTop() {
        var picker = SuggestionPicker()
        picker.update(Self.commands)
        picker.move(.down)
        picker.update(Array(Self.commands.prefix(2)))
        #expect(picker.highlighted?.title == "/clear")
    }

    @Test func fewerMatchesKeepTheHighlightInRange() {
        var picker = SuggestionPicker()
        picker.update(Self.commands)
        picker.move(.up)
        picker.update(Self.commands.map { ComposerSuggestion(id: $0.id, title: $0.title, detail: "changed", draft: $0.draft) })
        #expect(picker.highlighted?.title == "/context")
    }

    @Test func noMatchesNoHighlight() {
        var picker = SuggestionPicker()
        picker.move(.down)
        #expect(picker.highlighted == nil)
    }

    @Test func anAtSignStartsAMention() {
        typealias Query = FileMention.Query
        #expect(FileMention.query(in: "Tighten @no") == Query(before: "Tighten ", file: "no", heading: nil))
        #expect(FileMention.query(in: "@") == Query(before: "", file: "", heading: nil))
        #expect(FileMention.query(in: "See (@docs/a.md#In") == Query(before: "See (", file: "docs/a.md", heading: "In"))
        #expect(FileMention.query(in: "@\"my notes.md#First st") == Query(before: "", file: "my notes.md", heading: "First st"))
        #expect(FileMention.query(in: "me@example.com") == nil)
        #expect(FileMention.query(in: "@notes.md and") == nil && FileMention.query(in: "@\"my notes.md\"") == nil)
    }

    @Test func aMentionListsFilesAndSections() throws {
        let files = ["src/notes/deep.md", "docs/my notes.md", "notes.md", "src/app.swift"]
        let query = try #require(FileMention.query(in: "Fix @not"))
        let found = FileMention.files(query, in: files)
        #expect(found.map(\.id) == ["notes.md", "docs/my notes.md", "src/notes/deep.md"])
        #expect(found[0].draft == "Fix @notes.md " && found[1].draft == "Fix @\"docs/my notes.md\" ")
        let section = try #require(FileMention.query(in: "Fix @notes.md#st"))
        let sections = FileMention.sections(section, in: "# Notes\n\n## First steps\n\n## Later\n")
        #expect(sections.map(\.title) == ["First steps"] && sections[0].draft == "Fix @\"notes.md#First steps\" ")
    }

    @Test func attachedFilesReadAsALine() {
        let whole: [String: Any] = ["path": "docs/notes.md", "lineRange": "L1-L80", "truncated": true]
        let part: [String: Any] = ["path": "post.md", "heading": "Intro", "lineRange": "L1-L14", "truncated": false]
        #expect(DesertAntTranscripts.attached([whole, part]) == "Attached notes.md, cut short · post.md, lines 1–14")
        #expect(DesertAntTranscripts.attached([]) == nil)
    }

    @Test func expandsForThreeLinesOrALongDraft() {
        #expect(!ComposerDraft.worthExpanding("one\ntwo"))
        #expect(ComposerDraft.worthExpanding("one\ntwo\nthree"))
        #expect(ComposerDraft.worthExpanding(String(repeating: "a", count: 161)))
    }

    @Test func quoteGoesUnderTheDraft() {
        #expect(ComposerDraft.quoting(" line one\nline two \n", into: "") == "> line one\n> line two\n\n")
        #expect(ComposerDraft.quoting("q", into: "hi\n") == "hi\n\n> q\n\n")
    }

    @Test func messageCarriesThePaths() {
        #expect(ComposerDraft.message("  look ", paths: ["/tmp/a.png", "/tmp/b.png"]) == "look /tmp/a.png /tmp/b.png")
        #expect(ComposerDraft.message(" ", paths: ["/tmp/a.png"]) == "/tmp/a.png")
    }

    @Test func failedSendGoesBeforeWhatWasTypedSince() {
        #expect(ComposerDraft.restoring("sent", into: "") == "sent")
        #expect(ComposerDraft.restoring("sent", into: "new") == "sent new")
    }

    /// A draft saved halfway through a message that has since gone isn't brought back.
    @Test func aDraftOfTheSentMessageIsStale() {
        let sent = "Do you continue to work on the CUDA implementation?"
        #expect(ComposerDraft.isStale("Do you continue to work on the CUDA impleme", sent: sent))
        #expect(ComposerDraft.isStale(sent, sent: sent))
        #expect(!ComposerDraft.isStale("Something else", sent: sent))
        #expect(!ComposerDraft.isStale("Do you", sent: nil))
    }

    @Test func droppedPathsAreQuotedWhenNeeded() {
        #expect(ComposerDraft.droppedPaths(["/Users/me/Developer/app"]) == "/Users/me/Developer/app")
        #expect(ComposerDraft.droppedPaths(["/Users/me/My Files", "/tmp/a.txt"]) == "'/Users/me/My Files' /tmp/a.txt")
        #expect(ComposerDraft.droppedPaths(["/tmp/it's"]) == #"'/tmp/it'\''s'"#)
    }

    @Test func droppedPathsGoAtTheDraftsEnd() {
        #expect(ComposerDraft.adding(paths: ["/tmp/a.txt"], to: "") == "/tmp/a.txt ")
        #expect(ComposerDraft.adding(paths: ["/tmp/a.txt", "/tmp/b c"], to: "Read") == "Read /tmp/a.txt '/tmp/b c' ")
        #expect(ComposerDraft.adding(paths: ["/tmp/a.txt"], to: "Read\n") == "Read\n/tmp/a.txt ")
    }

    /// A web page's image comes with its link, and a drawing app's with an SVG first.
    @Test @MainActor func aDroppedImageIsReadInAFormatAgentsGet() async throws {
        let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        let provider = NSItemProvider(object: URL(string: "https://example.com/a.png")! as NSURL)
        for (type, data) in [(UTType.svg, Data("<svg/>".utf8)), (.png, png)] {
            provider.registerDataRepresentation(for: type, visibility: .all) { done in done(data, nil); return nil }
        }
        guard case .image(let image)? = await DroppedItem.read(provider) else { Issue.record("no image"); return }
        #expect(image.data == png)
        #expect(image.ext == "png")
        #expect(image.preview != nil)
    }

    @Test @MainActor func aDropThatIsNoImageReadsAsNothing() async {
        let broken = NSItemProvider()
        broken.registerDataRepresentation(for: .png, visibility: .all) { done in done(nil, CocoaError(.fileReadUnknown)); return nil }
        #expect(await DroppedItem.read(broken).map { _ in true } == nil)
        #expect(await DroppedItem.read(NSItemProvider(object: "text" as NSString)).map { _ in true } == nil)
    }

    @Test func returnSendsASlashCommand() {
        let commands = ["compact", "model", "review"]
        #expect(ComposerDraft.returnSends("/compact", commands: commands))
        #expect(ComposerDraft.returnSends("/model sonnet", commands: commands))
        #expect(!ComposerDraft.returnSends("/review\nthe new parser", commands: commands))
        #expect(!ComposerDraft.returnSends("/Users/me/Developer", commands: commands))
        #expect(!ComposerDraft.returnSends("/tmp/log.txt", commands: commands))
        #expect(!ComposerDraft.returnSends("/comp", commands: commands))
        #expect(!ComposerDraft.returnSends("Look at /tmp", commands: commands))
        #expect(!ComposerDraft.returnSends("/", commands: commands))
    }

    @Test func returnKeySubmitsOnlyWhenEnabledWithoutModifiersOrIME() {
        #expect(!ComposerDraft.shouldSubmitOnReturn(sendWithReturn: false, hasModifier: false, hasMarkedText: false))
        #expect(ComposerDraft.shouldSubmitOnReturn(sendWithReturn: true, hasModifier: false, hasMarkedText: false))
        #expect(!ComposerDraft.shouldSubmitOnReturn(sendWithReturn: true, hasModifier: true, hasMarkedText: false))
        #expect(!ComposerDraft.shouldSubmitOnReturn(sendWithReturn: true, hasModifier: false, hasMarkedText: true))
    }
}

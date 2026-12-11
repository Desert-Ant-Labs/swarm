import Foundation
import Testing
@testable import Swarm

/// How a message's text is read before it shows: pasted blocks, file links and inline markdown.
struct MessageTextTests {
    // MARK: - Segments

    @Test func plainTextIsOneSegment() {
        #expect(MessageSegment.parse("  fix the build \n") == [.text("fix the build")])
        #expect(MessageSegment.parse("   ").isEmpty)
    }

    @Test func aPasteSplitsTheText() {
        let text = "look at this\n<pasted_content id=\"1\">\nline one\nline two\n</pasted_content id=\"1\">\nthanks"
        #expect(ClaudeTranscripts().segments(of: text) == [.text("look at this"), .pasted("line one\nline two"), .text("thanks")])
    }

    @Test func anAgentWithoutPasteTagsKeepsTheTagsAsText() {
        #expect(MessageSegment.parse("a <pasted_content>b</pasted_content>") == [.text("a <pasted_content>b</pasted_content>")])
    }

    @Test func anUnclosedPasteTakesTheRest() {
        #expect(ClaudeTranscripts().segments(of: "a <pasted_content>\nrest of it") == [.text("a"), .pasted("rest of it")])
    }

    // MARK: - File links

    @Test func aBarePathBecomesALinkWithoutItsLine() {
        let linked = FileLinks.linkify("See /Users/me/app/Main.swift:12 for it.")
        #expect(linked == "See [/Users/me/app/Main.swift:12](swarm-file:/Users/me/app/Main.swift) for it.")
    }

    @Test func aCodeSpanWithAFileIsLinkedWhole() {
        #expect(FileLinks.linkify("Open `Sources/App.swift` now") == "Open [`Sources/App.swift`](swarm-file:Sources/App.swift) now")
    }

    @Test func codeThatIsNotAFileStaysAsItIs() {
        #expect(FileLinks.linkify("Run `npm test` and `a b/c.swift`") == "Run `npm test` and `a b/c.swift`")
        #expect(FileLinks.linkify("Visit https://example.com/a.html") == "Visit https://example.com/a.html")
    }

    @Test func fencedCodeIsLeftAlone() {
        let text = "```\ncat /etc/hosts.txt\n```\n/tmp/x.log"
        #expect(FileLinks.linkify(text) == "```\ncat /etc/hosts.txt\n```\n[/tmp/x.log](swarm-file:/tmp/x.log)")
    }

    @Test func aLinkReadsBackAsItsPath() throws {
        let url = try #require(URL(string: "swarm-file:/Users/me/My%20Notes.md"))
        #expect(FileLinks.path(of: url) == "/Users/me/My Notes.md")
        #expect(FileLinks.path(of: try #require(URL(string: "https://example.com/a.md"))) == nil)
    }

    @Test func singleLabelHostURLsBecomeLinksWithoutTouchingDottedOrExistingLinks() {
        #expect(FileLinks.linkify("  - http://dev-mac:8765/kernels/") == "  - [http://dev-mac:8765/kernels/](http://dev-mac:8765/kernels/)")
        #expect(FileLinks.linkify("Open (http://dev-mac:8765/index.html).") == "Open ([http://dev-mac:8765/index.html](http://dev-mac:8765/index.html)).")
        #expect(FileLinks.linkify("Try `http://localhost:3000` now") == "Try [`http://localhost:3000`](http://localhost:3000) now")
        #expect(FileLinks.linkify("See [preview](http://dev-mac:8765/kernels/)") == "See [preview](http://dev-mac:8765/kernels/)")
        #expect(FileLinks.linkify("See <http://dev-mac:8765/kernels/>") == "See <http://dev-mac:8765/kernels/>")
        #expect(FileLinks.linkify("Visit https://example.com/a.html") == "Visit https://example.com/a.html")
        #expect(FileLinks.linkify("http://192.0.2.1:8765/app") == "http://192.0.2.1:8765/app")
    }

    @Test func userBubbleParagraphsSpaceStackedSentencesButKeepListsTight() {
        let stacked = "How large is our sdk in an app now?\nWhich other model should we port?\nStatus?"
        #expect(MessageBody.paragraphs(of: stacked) == [
            "How large is our sdk in an app now?",
            "Which other model should we port?",
            "Status?",
        ])
        let list = "- First item.\n- Second item."
        #expect(MessageBody.paragraphs(of: list) == [list])
        let quoted = "> Line one.\n> Line two."
        #expect(MessageBody.paragraphs(of: quoted) == [quoted])
    }

    // MARK: - Inline markdown

    @Test func inlineMarkdownKeepsLineBreaksAndStyles() throws {
        let text = try #require(InlineMarkdown.attributed("**bold**\nnext line"))
        #expect(String(text.characters) == "bold\nnext line")
        let bold = text.runs.first { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
        #expect(bold.map { String(text[$0.range].characters) } == "bold")
    }

    @Test func findLightsUpEachMatch() throws {
        let text = try #require(InlineMarkdown.attributed("Café and cafe", finding: "cafe"))
        let lit = text.runs.filter { $0.backgroundColor != nil }.map { String(text[$0.range].characters) }
        #expect(lit == ["Café", "cafe"])
    }

    @Test func findInMarkdownSkipsCodeAndLinks() {
        let marked = FindMarks.mark(markdown: "fix `fix` [fix](https://fix.dev) fix", "fix")
        #expect(marked == "~~fix~~ `fix` [~~fix~~](https://fix.dev) ~~fix~~")
    }
}

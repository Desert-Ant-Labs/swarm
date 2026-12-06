import Testing
@testable import Swarm

/// What a right-click offers to copy in a message and in a tool step.
struct CopyMenuTests {
    @Test func aMessageOffersItsPathsAndCode() {
        let text = """
        Changed `Swarm/App/Main.swift:12` and /Users/me/app/README.md, then ran `npm run dev`.
        Run `npm run dev` again.
        ```sh
        rm -rf build
        ```
        """
        #expect(FileLinks.copyables(in: text) == [.path("Swarm/App/Main.swift"), .path("/Users/me/app/README.md"), .code("npm run dev")])
    }

    @Test func plainTextOffersNothingExtra() {
        #expect(FileLinks.copyables(in: "All done, nothing to copy.").isEmpty)
        #expect(MessageCopy.items("All done.").map(\.title) == ["Copy as Text", "Copy as Markdown"])
    }

    @Test func longValuesAreCutInTheMiddle() {
        let path = "/Users/me/Developer/project/Sources/Feature/Deeply/Nested/File.swift"
        let short = MessageCopy.shortened(path)
        #expect(short.count == 50 && short.hasPrefix("/Users/me/") && short.hasSuffix("Nested/File.swift"))
        #expect(MessageCopy.shortened("one\ntwo") == "one…")
    }

    @Test func aStepOffersWhatItRan() {
        let command = ToolCall(id: "1", name: "Bash", category: .command, summary: "List", detail: "ls -la", result: "a\nb")
        #expect(command.copyItems.map(\.title) == ["Copy Command", "Copy Output"])
        let read = ToolCall(id: "2", name: "Read", category: .read, summary: "Read a.swift", detail: "/x/a.swift")
        #expect(read.copyItems.map(\.title) == ["Copy Path", "Copy Name"])
    }
}

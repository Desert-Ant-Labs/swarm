import Testing
@testable import Swarm

/// Claude Code's folder trust check, read as a prompt for the conversation.
struct ClaudeTrustCheckTests {
    private static let screen = [
        "❯ claude",
        "────────────────────────────────────────",
        " Accessing workspace:",
        "",
        " /Users/me/web",
        "",
        " Quick safety check: Is this a project you created or one you trust? (Like your own code, a well-known open source project, or work from your team). If not, take a moment to review what's in this folder first.",
        "",
        " Claude Code'll be able to read, edit, and execute files here.",
        "",
        " ⚠ This folder configures hooks that can run commands without asking, declared in .claude/settings.json",
        "",
        " Trusting this folder loads .claude/settings.json (runs commands).",
        " Security guide",
        "",
        " ❯ No, exit",
        "   Yes, I trust this folder",
        "",
        " Enter to confirm · Esc to cancel",
    ]

    @Test func readsTheTrustCheckAsAShortQuestion() throws {
        let prompt = try #require(ClaudeScreen.prompt(in: Self.screen))
        #expect(prompt.question == "Is this a project you created or one you trust?")
        #expect(prompt.options.map(\.label) == ["No, exit", "Yes, I trust this folder"])
        #expect(prompt.selected == 0)
        #expect(prompt.context == ["Accessing workspace", "/Users/me/web",
                                   "⚠ This folder configures hooks that can run commands without asking, declared in .claude/settings.json"])
    }

    @Test func otherCursorMenusKeepTheirQuestion() throws {
        let screen = ["────", " Pick one?", "", " ❯ First", "   Second", "", " Enter to confirm · Esc to cancel"]
        let prompt = try #require(ClaudeScreen.prompt(in: screen))
        #expect(prompt.question == "Pick one?")
        #expect(prompt.context.isEmpty)
    }
}

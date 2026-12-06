import Testing
@testable import Swarm

struct ClaudeCommandsTests {
    @Test func builtInsIncludeSignInWithoutTheHostsList() {
        let names = ClaudeTranscripts.withBuiltIns([]).map(\.name)
        #expect(names.contains("login") && names.contains("logout"))
    }

    @Test func aHostCommandReplacesTheBuiltInOfTheSameName() {
        let all = ClaudeTranscripts.withBuiltIns([SlashCommand(name: "login", detail: "mine"), SlashCommand(name: "ship", detail: "")])
        #expect(all.filter { $0.name == "login" }.map(\.detail) == ["mine"])
        #expect(all.contains { $0.name == "ship" })
        #expect(SlashCommand.matches("/log", in: all).map(\.name).contains("logout"))
    }
}

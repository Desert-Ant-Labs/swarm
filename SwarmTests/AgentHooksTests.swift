import Foundation
import Testing
@testable import Swarm

/// What each agent's plugin answers for the shared code, which names no agent itself.
struct AgentHooksTests {
    private static let questions = [
        ToolCall.Question(header: "Auth", text: "Which login?", answer: nil),
        ToolCall.Question(header: "Scope", text: "How wide?", answer: nil),
    ]

    @Test func claudeReadsEachAnswerFromTheResult() {
        let result = #"User has answered your questions: "Which login?"="Passkeys", "How wide?"="Just the app". You can now continue."#
        let answered = ClaudeTranscripts().answers(inResult: result, to: Self.questions)
        #expect(answered.map(\.answer) == ["Passkeys", "Just the app"])
    }

    @Test func anAnswerMissingFromTheResultStaysOpen() {
        let answered = ClaudeTranscripts().answers(inResult: #"answered: "Which login?"="Passkeys""#, to: Self.questions)
        #expect(answered.map(\.answer) == ["Passkeys", nil])
    }

    /// An agent without question tools leaves the questions as they are.
    @Test func otherAgentsLeaveQuestionsAlone() {
        let answered = CodexTranscripts().answers(inResult: #""Which login?"="Passkeys""#, to: Self.questions)
        #expect(answered.map(\.answer) == [nil, nil])
    }

    @Test func claudeSubmitsItsReviewWithItsSubmitRow() {
        var review = AgentPrompt(question: "Review your answers",
                                 options: [.init(key: "1", label: "Submit answers"), .init(key: "2", label: "Cancel")])
        review.answers = [.init(question: "Which login?", answer: "Passkeys")]
        #expect(ClaudePlugin().submitChoice(inReview: review)?.key == "1")
        #expect(CodexPlugin().submitChoice(inReview: review) == nil)
    }

    @Test func claudesModelWindowsAreNamedByClaude() throws {
        let json = #"{"rate_limits": {"seven_day_opus": {"used_percentage": 40}, "five_hour": {"used_percentage": 10}}}"#
        let usage = try #require(SessionUsage(claudeStatus: Data(json.utf8)))
        #expect(usage.limits.map(\.label) == ["5-hour", "Weekly · Opus"])
        #expect(SessionUsage.Limit(key: "two_day", percent: 1, resetsAt: nil).label == "Two Day")
    }

    @Test func onlyClaudeWarnsAboutAnAPIKey() {
        #expect(ClaudeTranscripts().apiKeyNote != nil)
        #expect(CodexTranscripts().apiKeyNote == nil)
    }
}

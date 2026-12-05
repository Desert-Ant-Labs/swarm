import Foundation
import Testing
@testable import Swarm

/// Telling when a message sent from the app arrived in the transcript.
struct ConversationPendingTests {
    @Test func matchesEitherWayRound() {
        #expect(PendingMessages.matches(sent: "fix it", arrived: "fix it", images: 0))
        // An agent folds queued messages into one.
        #expect(PendingMessages.matches(sent: "fix it", arrived: "fix it then test", images: 0))
        #expect(PendingMessages.matches(sent: "fix it then test", arrived: "fix it", images: 0))
        #expect(!PendingMessages.matches(sent: "fix it", arrived: "ship it", images: 0))
    }

    @Test func imagesAloneMatchImagesAlone() {
        #expect(PendingMessages.matches(sent: "", arrived: "", images: 2))
        #expect(!PendingMessages.matches(sent: "", arrived: "", images: 0))
        #expect(!PendingMessages.matches(sent: "", arrived: "words", images: 1))
        #expect(!PendingMessages.matches(sent: "words", arrived: "", images: 1))
    }

    @Test func normalizingIgnoresCaseSpacingAndUploads() {
        let pending = PendingMessages()
        #expect(pending.normalized("  Fix   THE\nbuild ") == "fix the build")
        #expect(pending.normalized("See /Users/me/.cache/swarm/image-1.png please") == "see please")
    }

    @Test func arrivalSettlesAndTakesThePlace() {
        var pending = PendingMessages()
        let message = PendingMessage(text: "Run the tests")
        pending.add(message)
        pending.add(PendingMessage(text: "Then deploy"))
        pending.settle(with: .message(id: "u1", text: "run the  tests", images: 0))
        #expect(pending.all.map(\.text) == ["Then deploy"])
        #expect(pending.tookPlace == ["u1"])
        pending.settle(with: .message(id: "u2", text: "Something else", images: 0))
        #expect(pending.all.count == 1)
        #expect(!pending.tookPlace.contains("u2"))
    }

    @Test func imageSentAloneSettlesByItsPath() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "/Users/me/.cache/swarm/image-7.png"))
        pending.settle(with: .imageSource("/Users/me/.cache/swarm/image-7.png"))
        #expect(pending.isEmpty)
    }

    @Test func answerSettles() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "The second one"))
        pending.settle(with: .answer(#"User answered: "Which?"="The second one". You can now continue"#))
        #expect(pending.isEmpty)
    }

    @Test func oldMessagesExpireAndStick() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "Hello"))
        #expect(!pending.hasStuck(now: .now))
        #expect(pending.hasStuck(now: .now.addingTimeInterval(20)))
        pending.settle(with: .message(id: "x", text: "unrelated", images: 0), now: .now.addingTimeInterval(31 * 60))
        #expect(pending.isEmpty)
    }

    @Test func resetForANewTranscript() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "Hello"))
        pending.settle(with: .message(id: "u", text: "Hello", images: 0))
        pending.add(PendingMessage(text: "Again"))
        pending.reset(keepingMessages: true)
        #expect(pending.tookPlace.isEmpty && pending.all.count == 1)
        pending.reset(keepingMessages: false)
        #expect(pending.isEmpty)
    }

    @Test func promptKeepsTheFooterItHides() {
        let before = ScreenState(footer: ["2 background tasks"], mode: .plan)
        var menu = ScreenState(prompt: AgentPrompt(question: "Allow?", options: []), footer: ["menu border"], mode: .standard)
        #expect(menu.shown(over: before).footer == before.footer)
        #expect(menu.shown(over: before).mode == .plan)
        menu.prompt = nil
        #expect(menu.shown(over: before) == menu)
    }
}

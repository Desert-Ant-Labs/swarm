import Testing
@testable import SwarmHost

/// The lines `swarm clipboard watch` prints for the app.
struct ClipboardFrameTests {
    @Test func textSurvivesTheLine() {
        let text = "héllo ✓\ttabs\nand lines"
        let line = ClipboardFrame.text(text)
        #expect(!line.contains("\n"))
        #expect(ClipboardFrame.parse(Substring(line)) == text)
    }

    @Test func aHeartbeatCarriesNoText() {
        #expect(ClipboardFrame.parse(Substring(ClipboardFrame.heartbeat)) == nil)
        #expect(ClipboardFrame.parse("T not base64!") == nil)
    }

    @Test func theCommandParses() throws {
        #expect(try SwarmCommand.parse(["clipboard", "watch"]) == .clipboard(watch: true))
        #expect(try SwarmCommand.parse(["clipboard", "set"]) == .clipboard(watch: false))
        #expect(throws: SwarmCommand.UsageError.self) { try SwarmCommand.parse(["clipboard"]) }
        #expect(SwarmCommand.clipboard(watch: true).host == nil)
    }
}

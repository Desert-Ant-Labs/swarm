import Foundation
import Testing
@testable import Swarm

/// Grouping turns a transcript's items into the rows the chat draws.
struct ChatBlockTests {
    @Test func emptyTranscriptHasNoBlocks() {
        #expect(ChatBlock.group([]).isEmpty)
    }
}

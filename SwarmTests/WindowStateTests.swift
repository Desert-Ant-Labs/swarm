import SwiftUI
import Testing
@testable import Swarm

@MainActor
struct WindowStateTests {
    @Test func aWindowOpenedForASessionStartsWithoutTheSidebar() {
        #expect(WindowState(session: "mini/api").columns == .detailOnly)
        #expect(WindowState(session: nil).columns == .all)
    }
}

struct TappedMessageTests {
    /// A tapped push names a transcript entry; the thread scrolls to the block that shows it.
    @Test func anEntryFindsTheBlockShowingIt() {
        let items = [
            ChatItem(id: "u1", kind: .user("hi")),
            ChatItem(id: "a1-0", kind: .assistant("First")),
            ChatItem(id: "a2-0", kind: .assistant("Second")),
        ]
        let blocks = [ChatBlock(id: "u1", content: .user("hi", [])), ChatBlock(id: "a1-0", content: .assistant("First")),
                      ChatBlock(id: "a2-0", content: .assistant("Second"))]
        #expect(ChatBlocks.block(showing: "a2", items: items, blocks: blocks) == "a2-0")
        #expect(ChatBlocks.block(showing: "a1", items: items, blocks: blocks) == "a1-0")
        #expect(ChatBlocks.block(showing: "missing", items: items, blocks: blocks) == nil)
    }
}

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

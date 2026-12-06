import SwiftUI
import Testing
@testable import Swarm

struct UsageColorTests {
    @Test func orangeFrom80AndRedFrom95() {
        #expect(Theme.usage(79) == nil)
        #expect(Theme.usage(80) == Theme.warning)
        #expect(Theme.usage(94) == Theme.warning)
        #expect(Theme.usage(95) == Theme.destructive)
        #expect(Theme.usage(100) == Theme.destructive)
    }
}

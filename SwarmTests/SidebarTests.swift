import CoreGraphics
import Testing
@testable import Swarm

/// Dragging the sidebar's edge: where it lands, and when letting go hides it.
struct SidebarTests {
    private let least = ColumnLayout.sidebarMinWidth, most = ColumnLayout.sidebarMaxWidth

    @Test func landsWhereDraggedWithinItsRange() {
        #expect(SidebarResize.landing(least + 10) == least + 10)
    }

    @Test func clampsToItsRange() {
        #expect(SidebarResize.landing(most + 50) == most)
        #expect(SidebarResize.landing(least - 10) == least)
    }

    @Test func hidesWellPastItsNarrowest() {
        #expect(SidebarResize.landing(least - SidebarResize.hideReach - 1) == nil)
        #expect(SidebarResize.hides(least - SidebarResize.hideReach - 1))
        #expect(!SidebarResize.hides(least - SidebarResize.hideReach))
    }

    @Test func guideFollowsTheFingerOnceItWouldHide() {
        #expect(SidebarResize.guide(40) == 40)
        #expect(SidebarResize.guide(-20) == 0)
        #expect(SidebarResize.guide(least - 10) == least)
    }
}

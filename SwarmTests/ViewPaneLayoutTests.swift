import CoreGraphics
import Foundation
import Testing
@testable import Swarm

/// Where the panes sit in the window, and where a session dragged over them lands.
struct ViewPaneLayoutTests {
    private static let window = CGRect(x: 0, y: 0, width: 1001, height: 800)

    private static func sideBySide() -> (PaneLayout, first: UUID, second: UUID) {
        var layout = PaneLayout(session: "a")
        let first = layout.panes[0].id
        let second = layout.split(first, .sideBySide, showing: "b")!
        return (layout, first, second)
    }

    @Test func aLonePaneFillsTheWindow() {
        let layout = PaneLayout(session: "a")
        let frames = layout.frames(in: Self.window)
        #expect(frames.panes[layout.panes[0].id] == Self.window)
        #expect(frames.dividers.isEmpty)
    }

    @Test func aSplitShareTheRoomAroundTheDivider() {
        let (layout, first, second) = Self.sideBySide()
        let frames = layout.frames(in: Self.window)
        let a = frames.panes[first]!, b = frames.panes[second]!
        #expect(a.width + PaneLayout.dividerWidth + b.width == Self.window.width)
        #expect(a.maxX + PaneLayout.dividerWidth == b.minX)
        #expect(frames.dividers.count == 1)
    }

    @Test func aDragStopsAtTheSmallestPane() {
        let (layout, first, _) = Self.sideBySide()
        let split = layout.frames(in: Self.window).dividers[0].id
        let frames = layout.frames(in: Self.window, dragging: (split, 0.01))
        #expect(frames.panes[first]!.width == PaneLayout.minPaneWidth)
    }

    @Test func withoutRoomEachSideGetsItsShare() {
        let (layout, first, second) = Self.sideBySide()
        let narrow = CGRect(x: 0, y: 0, width: 301, height: 800)
        let frames = layout.frames(in: narrow)
        #expect(frames.panes[first]!.width == frames.panes[second]!.width)
    }

    @Test func aLonePaneSplitsTowardTheNearerSide() {
        let layout = PaneLayout(session: "a")
        let frames = layout.frames(in: Self.window)
        let left = PaneDropTarget.at(CGPoint(x: 400, y: 400), in: frames, splits: true)
        #expect(left?.edge == .leading)
        let right = PaneDropTarget.at(CGPoint(x: 600, y: 400), in: frames, splits: true)
        #expect(right?.edge == .trailing)
        #expect(right?.rect.minX == Self.window.midX)
    }

    @Test func aLonePaneStacksNearTheTop() {
        let layout = PaneLayout(session: "a")
        let target = PaneDropTarget.at(CGPoint(x: 500, y: 50), in: layout.frames(in: Self.window), splits: true)
        #expect(target?.edge == .top)
    }

    @Test func theMiddleOfASplitPaneReplacesIt() {
        let (layout, first, _) = Self.sideBySide()
        let frames = layout.frames(in: Self.window)
        let middle = CGPoint(x: frames.panes[first]!.midX, y: frames.panes[first]!.midY)
        let target = PaneDropTarget.at(middle, in: frames, splits: true)
        #expect(target?.pane == first)
        #expect(target?.edge == nil)
    }

    @Test func noRoomForPanesReplaces() {
        let layout = PaneLayout(session: "a")
        let target = PaneDropTarget.at(CGPoint(x: 10, y: 400), in: layout.frames(in: Self.window), splits: false)
        #expect(target?.edge == nil)
    }

    @Test func outsideThePanesNothing() {
        let layout = PaneLayout(session: "a")
        #expect(PaneDropTarget.at(CGPoint(x: -5, y: 10), in: layout.frames(in: Self.window), splits: true) == nil)
    }
}

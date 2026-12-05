import CoreGraphics
import Foundation

extension PaneLayout {
    struct Frames: Equatable {
        var panes: [UUID: CGRect] = [:]
        var dividers: [Divider] = []
    }

    /// A split's divider: the line between its panes, and the room the split has, for dragging.
    struct Divider: Identifiable, Equatable {
        let id: UUID
        let orientation: Orientation
        let line: CGRect
        let bounds: CGRect
        let range: ClosedRange<Double>
    }

    /// The smallest a pane gets while there's room for it.
    static let minPaneWidth: CGFloat = 260
    static let minPaneHeight: CGFloat = 160

    func frames(in rect: CGRect, dragging: (split: UUID, fraction: Double)? = nil) -> Frames {
        var out = Frames()
        place(root, in: rect, dragging: dragging, into: &out)
        return out
    }

    private func place(_ node: Node, in rect: CGRect, dragging: (split: UUID, fraction: Double)?, into out: inout Frames) {
        switch node {
        case .pane(let pane):
            out.panes[pane.id] = rect
        case .split(let split):
            let across = split.orientation == .sideBySide
            let room = (across ? rect.width : rect.height) - Self.dividerWidth
            let firstLeast = Self.minimum(split.first, split.orientation)
            let secondLeast = Self.minimum(split.second, split.orientation)
            // Without room for both, each side gets its share of what they need.
            let range: ClosedRange<Double> = room >= firstLeast + secondLeast
                ? Double(firstLeast / room)...Double(1 - secondLeast / room)
                : { let f = Double(firstLeast / (firstLeast + secondLeast)); return f...f }()
            let wanted = dragging?.split == split.id ? dragging!.fraction : split.fraction
            let first = (room * min(max(wanted, range.lowerBound), range.upperBound)).rounded()
            let a, line, b: CGRect
            if across {
                a = CGRect(x: rect.minX, y: rect.minY, width: first, height: rect.height)
                line = CGRect(x: a.maxX, y: rect.minY, width: Self.dividerWidth, height: rect.height)
                b = CGRect(x: line.maxX, y: rect.minY, width: rect.maxX - line.maxX, height: rect.height)
            } else {
                a = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: first)
                line = CGRect(x: rect.minX, y: a.maxY, width: rect.width, height: Self.dividerWidth)
                b = CGRect(x: rect.minX, y: line.maxY, width: rect.width, height: rect.maxY - line.maxY)
            }
            out.dividers.append(Divider(id: split.id, orientation: split.orientation, line: line, bounds: rect, range: range))
            place(split.first, in: a, dragging: dragging, into: &out)
            place(split.second, in: b, dragging: dragging, into: &out)
        }
    }

    static let dividerWidth: CGFloat = 1

    /// The least room a node needs along `orientation`'s axis: its panes in a row add up, side
    /// by side across it the widest counts.
    static func minimum(_ node: Node, _ orientation: Orientation) -> CGFloat {
        switch node {
        case .pane:
            return orientation == .sideBySide ? minPaneWidth : minPaneHeight
        case .split(let s):
            let a = minimum(s.first, orientation), b = minimum(s.second, orientation)
            return s.orientation == orientation ? a + dividerWidth + b : max(a, b)
        }
    }
}

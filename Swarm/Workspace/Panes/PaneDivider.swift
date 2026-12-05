import SwiftUI

/// The line between two panes. Drag it to resize them; double-click or double-tap it to even them out.
struct PaneDivider: View {
    let divider: PaneLayout.Divider
    let onDrag: (Double) -> Void
    let onEnd: (Double) -> Void

    /// How far either side of the line a drag can start: little on the Mac, where the pane's
    /// scroll bar sits beside it, more for a finger.
    #if os(macOS)
    private static let grab: CGFloat = 3
    #else
    private static let grab: CGFloat = 6
    #endif

    private var across: Bool { divider.orientation == .sideBySide }

    var body: some View {
        let line = divider.line
        let handle = across ? line.insetBy(dx: -Self.grab, dy: 0) : line.insetBy(dx: 0, dy: -Self.grab)
        ZStack {
            Rectangle().fill(Theme.track)
                .frame(width: line.width, height: line.height)
        }
        .frame(width: handle.width, height: handle.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(PaneArea.space))
                .onChanged { onDrag(fraction(at: $0.location)) }
                .onEnded { onEnd(fraction(at: $0.location)) }
        )
        .onTapGesture(count: 2) { onEnd(0.5) }
        #if os(macOS)
        .pointerStyle(across ? .columnResize : .rowResize)
        #endif
        .position(x: handle.midX, y: handle.midY)
        .accessibilityElement()
        .accessibilityLabel("Pane divider")
        .accessibilityHint("Drag to resize the panes")
    }

    /// The first pane's share for a point in the panes' space.
    private func fraction(at point: CGPoint) -> Double {
        let bounds = divider.bounds
        let position = across ? point.x : point.y
        let start = across ? bounds.minX : bounds.minY
        let room = (across ? bounds.width : bounds.height) - PaneLayout.dividerWidth
        guard room > 0 else { return 0.5 }
        return min(max(Double((position - start) / room), divider.range.lowerBound), divider.range.upperBound)
    }
}

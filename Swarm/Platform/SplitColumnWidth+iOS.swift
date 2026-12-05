import SwiftUI
import UIKit

extension View {
    /// Sets the sidebar's width on the split view itself. iOS keeps a SwiftUI sidebar at least
    /// about 320 points wide whatever `navigationSplitViewColumnWidth` asks; the split view
    /// under it takes a narrower one.
    func sidebarWidth(min: CGFloat, ideal: CGFloat, max: CGFloat) -> some View {
        background(SplitColumnWidth(min: min, ideal: ideal, max: max).frame(width: 0, height: 0))
    }
}

private struct SplitColumnWidth: UIViewControllerRepresentable {
    let min: CGFloat
    let ideal: CGFloat
    let max: CGFloat

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.widths = (min, ideal, max)
        probe.apply()
    }

    /// Placed in the sidebar's column, so its split view controller is the one to set.
    final class Probe: UIViewController {
        var widths: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (0, 0, 0)

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        func apply() {
            guard widths.ideal > 0, let split = splitViewController else { return }
            if split.minimumPrimaryColumnWidth != widths.min { split.minimumPrimaryColumnWidth = widths.min }
            if split.maximumPrimaryColumnWidth != widths.max { split.maximumPrimaryColumnWidth = widths.max }
            if split.preferredPrimaryColumnWidth != widths.ideal { split.preferredPrimaryColumnWidth = widths.ideal }
        }
    }
}

/// A strip along a column's edge, with a grabber in its middle, that drags the column's width:
/// `dragging` with each move, `ended` once on release. The widths are as dragged, unclamped,
/// so a caller can read a drag past the narrowest as a wish to hide the column.
struct ColumnResizeHandle: View {
    /// The column's edge the strip sits on: leading for a panel on the right, trailing for the sidebar.
    let edge: HorizontalEdge
    let width: CGFloat
    var dragging: (CGFloat) -> Void
    var ended: (CGFloat) -> Void
    @State private var start: CGFloat?

    var body: some View {
        let sign: CGFloat = edge == .leading ? -1 : 1
        Color.clear
            .frame(width: 24)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // Always shown, faintly, so the edge reads as something to drag.
            .overlay(alignment: edge == .leading ? .leading : .trailing) {
                Capsule()
                    .fill(start == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                    .frame(width: start == nil ? 4 : 6, height: start == nil ? 36 : 48)
                    .offset(x: sign * (start == nil ? 2 : 3))
                    .animation(Motion.quick, value: start == nil)
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    let from = start ?? width
                    if start == nil { start = from }
                    dragging(from + sign * value.translation.width)
                }
                .onEnded { value in
                    ended((start ?? width) + sign * value.translation.width)
                    start = nil
                })
            .accessibilityHidden(true)
    }
}

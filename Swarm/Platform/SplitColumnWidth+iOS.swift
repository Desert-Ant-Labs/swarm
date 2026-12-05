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

/// A strip along the panel's leading edge, with a grabber in its middle, that drags the panel's
/// width: `dragging` with each move, `ended` once on release.
struct PanelResizeHandle: View {
    let width: CGFloat
    let min: CGFloat
    let max: CGFloat
    var dragging: (CGFloat) -> Void
    var ended: (CGFloat) -> Void
    @State private var start: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: 20)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // Always shown, faintly, so the edge reads as something to drag.
            .overlay {
                Capsule()
                    .fill(start == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                    .frame(width: start == nil ? 4 : 6, height: start == nil ? 36 : 48)
                    .animation(Motion.quick, value: start == nil)
            }
            .offset(x: -10)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    let from = start ?? width
                    if start == nil { start = from }
                    dragging(clamped(from - value.translation.width))
                }
                .onEnded { value in
                    ended(clamped((start ?? width) - value.translation.width))
                    start = nil
                })
            .accessibilityHidden(true)
    }

    private func clamped(_ w: CGFloat) -> CGFloat { Swift.min(Swift.max(w, min), max) }
}

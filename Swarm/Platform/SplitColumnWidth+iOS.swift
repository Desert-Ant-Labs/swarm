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

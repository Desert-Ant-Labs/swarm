#if os(iOS)
import UIKit

/// The one control SwiftUI draws in the system's gray that takes other colors: segmented
/// pickers, set once at launch so no view styles its own. The track is the surface, cream in
/// light, and the chosen segment the accent, as a switch takes it from the tint when on.
enum ControlAppearance {
    @MainActor static func apply() {
        let segments = UISegmentedControl.appearance()
        segments.backgroundColor = Theme.platformColor(Theme.palette.surface)
        segments.selectedSegmentTintColor = Theme.platformColor(Theme.palette.accent)
        segments.setTitleTextAttributes([.foregroundColor: Theme.platformColor(Theme.palette.onAccent)], for: .selected)
    }
}
#endif

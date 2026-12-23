import SwiftUI

/// How long an item stays on a toolbar that runs out of room, before it folds into the overflow.
enum ToolbarPriority { case high, low }

extension ToolbarContent {
    /// Items without a priority fold between these two (iOS 27 and macOS 27 and later).
    @ToolbarContentBuilder
    func toolbarPriority(_ priority: ToolbarPriority) -> some ToolbarContent {
        if #available(iOS 27, macOS 27, *) {
            visibilityPriority(priority == .high ? .high : .low)
        } else {
            self
        }
    }
}

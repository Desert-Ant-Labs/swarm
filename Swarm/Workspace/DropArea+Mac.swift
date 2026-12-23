import SwiftUI

extension View {
    /// Takes images, files and folders dropped anywhere on the view, but on a text field, which
    /// takes its own to put a path where it was dropped.
    func takesDrops(isEnabled: Bool = true, targeted: @escaping (Bool) -> Void = { _ in },
                    take: @escaping ([NSItemProvider]) -> Void) -> some View {
        onDrop(of: isEnabled ? DroppedItem.types : [], delegate: DropArea(targeted: targeted, take: take))
    }
}

/// Follows the drag itself: `onDrop`'s own `isTargeted` now and then stays on after a drop.
private struct DropArea: DropDelegate {
    let targeted: (Bool) -> Void
    let take: ([NSItemProvider]) -> Void

    func dropEntered(info: DropInfo) { targeted(true) }
    func dropExited(info: DropInfo) { targeted(false) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func performDrop(info: DropInfo) -> Bool {
        targeted(false)
        take(info.itemProviders(for: DroppedItem.types))
        return true
    }
}

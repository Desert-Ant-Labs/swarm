import SwiftUI

/// Where a dragged sidebar edge lands. Widths are as dragged, so a drag well past the narrowest
/// reads as a wish to hide the sidebar.
enum SidebarResize {
    /// Dragged this far past its narrowest, the sidebar hides on release.
    static let hideReach: CGFloat = 80

    static func hides(_ width: CGFloat) -> Bool { width < ColumnLayout.sidebarMinWidth - hideReach }

    /// The width it takes on release, nil when it hides.
    static func landing(_ width: CGFloat) -> CGFloat? {
        hides(width) ? nil : min(max(width, ColumnLayout.sidebarMinWidth), ColumnLayout.sidebarMaxWidth)
    }

    /// Where the guide line is drawn while dragging: at the landing width, or under the finger once it would hide.
    static func guide(_ width: CGFloat) -> CGFloat { landing(width) ?? max(width, 0) }
}

/// Where the sidebar's edge will land, drawn over the split view while it's dragged: moving
/// the column itself reflowed the session with every move. Faded when letting go would hide it.
struct SidebarDragGuide: View {
    let width: CGFloat?

    var body: some View {
        if let width {
            Rectangle()
                .fill(Theme.accent.opacity(SidebarResize.hides(width) ? 0.3 : 0.8))
                .frame(width: 2)
                .ignoresSafeArea()
                .offset(x: SidebarResize.guide(width) - 1)
                .allowsHitTesting(false)
        }
    }
}

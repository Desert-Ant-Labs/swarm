import SwiftUI

/// One pane: its session, or a prompt to pick one, under a header naming it when the window is split.
struct PaneView: View {
    let pane: PaneLayout.Pane
    let focused: Bool
    let isSplit: Bool

    var body: some View {
        Group {
            if let id = pane.session {
                WorkspaceView(id: id).id(id)
                    .transition(.opacity)
            } else {
                EmptyPane(pane: pane.id)
                    .transition(.opacity)
            }
        }
        .animation(Motion.quick, value: pane.session)
        .environment(\.paneIsFocused, focused || !isSplit)
        .environment(\.inSplit, isSplit)
        .safeAreaInset(edge: .top, spacing: 0) {
            if isSplit { PaneHeader(pane: pane, focused: focused) }
        }
    }
}

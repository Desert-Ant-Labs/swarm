import SwiftUI

/// Opens a session in a new pane beside or below the focused one, from its row's menu. Shown when
/// the window has room for panes and no pane shows the session yet.
struct OpenInSplitButtons: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        if model.panesFit, model.layout.pane(showing: id) == nil {
            Button("Open on the Right", systemImage: "rectangle.split.2x1") { open(.sideBySide) }
                .disabled(!model.canSplit)
            Button("Open Below", systemImage: "rectangle.split.1x2") { open(.stacked) }
                .disabled(!model.canSplit)
            Divider()
        }
    }

    private func open(_ orientation: PaneLayout.Orientation) {
        withAnimation(Motion.gentle) { model.split(orientation, showing: id) }
    }
}

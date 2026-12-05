import SwiftUI

/// The session's own actions, from a right-click around the messages. A view of its own, so the
/// panes it reads redraw only the menu.
struct ThreadBackgroundMenu: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        Button("Show Terminal", systemImage: "apple.terminal") {
            withAnimation(Motion.gentle) { model.toggleMode(for: id) }
        }
        Button("Find", systemImage: "magnifyingglass") { model.findInConversation += 1 }
        if model.panesFit {
            Divider()
            Button("Split Right", systemImage: "rectangle.split.2x1") { withAnimation(Motion.gentle) { model.split(.sideBySide) } }
                .disabled(!model.canSplit)
            Button("Split Down", systemImage: "rectangle.split.1x2") { withAnimation(Motion.gentle) { model.split(.stacked) } }
                .disabled(!model.canSplit)
            if model.layout.isSplit {
                Button("Close Pane", systemImage: "xmark.rectangle") { withAnimation(Motion.gentle) { model.closePane() } }
            }
        }
    }
}

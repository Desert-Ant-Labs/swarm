import SwiftUI

/// The session's own actions, from a right-click around the messages.
struct ThreadBackgroundMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    let id: String

    var body: some View {
        Button("Show Terminal", systemImage: "apple.terminal") {
            withAnimation(Motion.gentle) { model.toggleMode(for: id) }
        }
        Button("Find", systemImage: "magnifyingglass") { window.findInConversation += 1 }
        Divider()
        Button("Move to New Window", systemImage: "macwindow.badge.plus") { model.openInNewWindow(id) }
    }
}

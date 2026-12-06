import SwiftUI

/// Opens a session in a window of its own, from its row's menu. Shown where the device has
/// windows: the Mac, and an iPad.
struct OpenInNewWindowButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    let id: String

    var body: some View {
        if multipleWindows {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") { model.openInNewWindow(id) }
            Divider()
        }
    }
}

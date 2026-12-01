import SwiftUI

@main
struct SwarmApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Theme.accent)
                .appAppearance()
        }
        .commands { SwarmCommands(model: model) }
        .backgroundTask(.appRefresh(BackgroundRefresh.id)) { await model.backgroundRefresh() }
        FileWindowScene(model: model)
    }
}

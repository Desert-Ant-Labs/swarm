import SwiftUI

@main
struct SwarmApp: App {
    @State private var model = AppModel()
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate

    var body: some Scene {
        WindowGroup(id: MainWindow.id, for: String.self) { $session in
            MainWindow(session: $session)
                .environment(model)
                .tint(Theme.accent)
                .appAppearance()
        }
        .commands {
            SwarmCommands(model: model)
            PersonalDataCommands()
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.id)) { await model.backgroundRefresh() }
        FileWindowScene(model: model)
    }
}

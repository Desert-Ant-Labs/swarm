import SwiftUI

extension EnvironmentValues {
    /// Whether the list fills a phone-width window rather than a column. Set by the parent view,
    /// since a sidebar column reports a compact width of its own.
    @Entry var listFillsWindow = false
}

/// The list's toolbar actions: New Session on the Mac (iOS puts it at the bottom of the sidebar),
/// and on a phone-width screen Settings while no session is open. Beside a sidebar, the main
/// toolbar has Settings, so it stays when the sidebar is hidden.
struct SessionActions: ToolbarContent {
    @Environment(WindowState.self) private var window
    @Environment(\.listFillsWindow) private var listFillsWindow

    var body: some ToolbarContent {
        #if os(macOS)
        ToolbarItem(placement: .primaryAction) {
            Button { window.showNewSession = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("New Session")
        }
        #else
        if listFillsWindow, window.selectedID == nil {
            ToolbarItem(placement: .primaryAction) { SettingsButton() }
        }
        #endif
    }
}

#if os(iOS)
/// Settings in a toolbar while no session is open; with one open, it's in the session's menu.
struct SettingsButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityLabel("Settings")
    }
}
#endif

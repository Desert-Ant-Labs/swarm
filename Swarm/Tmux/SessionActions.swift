import SwiftUI

extension EnvironmentValues {
    /// Whether the list fills a phone-width window rather than a column. Set by the parent view,
    /// since a sidebar column reports a compact width of its own.
    @Entry var listFillsWindow = false
}

/// The list's toolbar actions: New Session, and on iOS Settings while no session is open.
/// The Mac has ⌘N and Settings in its menus.
struct SessionActions: ToolbarContent {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { window.showNewSession = true } label: { Image(systemName: "plus") }
                #if os(iOS)
                .keyboardShortcut("n", modifiers: .command)
                #endif
                .accessibilityLabel("New Session")
            #if os(iOS)
            if window.selectedID == nil {
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                    .keyboardShortcut(",", modifiers: .command)
                    .accessibilityLabel("Settings")
            }
            #endif
        }
    }
}

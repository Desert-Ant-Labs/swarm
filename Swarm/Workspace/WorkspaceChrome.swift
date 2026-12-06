import SwiftUI
import PhotosUI

/// What a session's toolbar keeps between its buttons and the session: the photos it's attaching,
/// a new terminal being named, and whether the keyboard is up. Held by the model, since on the Duo
/// the buttons move to the side panel's bar while a panel is open, and both places share it.
@MainActor
@Observable
final class WorkspaceChrome {
    var photos: [PhotosPickerItem] = []
    var uploading = false
    var newTerminalName: String?
    var keyboardUp = false
}

extension EnvironmentValues {
    /// The session whose buttons the side panel's bar carries: on the Duo, the panel's bar is the rail.
    @Entry var railSession: String? = nil
}

extension AppModel {
    /// Whether the session's side panel, open at the window's trailing edge on the Duo, takes its
    /// buttons onto the rail. Files and pins only: the screen has a bar of its own.
    func panelHasRail(_ id: String, in window: WindowState, regular: Bool) -> Bool {
        #if os(iOS)
        regular && window.onRail && (files.isOpen(id) || pinsInPanel.contains(id)) && screenInPanel[id] == nil
        #else
        false
        #endif
    }
}

/// The session's buttons on a side panel's bar, when the panel is on the Duo's rail.
struct RailSessionToolbar: ToolbarContent {
    let id: String
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        // With the keyboard up the rail has room for the panel's own buttons only: the session's
        // ••• beside the panel's made two.
        if let terminal = model.terminals.existing(id), !model.chrome(id).keyboardUp {
            let chrome = model.chrome(id)
            WorkspaceToolbar(id: id, terminal: terminal, isToolbarCrowded: chrome.keyboardUp, isMinimal: chrome.keyboardUp,
                             transcriptBlocked: model.existingConversation(id: id, identity: model.sessions.identity(of: id))?.blocked == true,
                             photos: Bindable(chrome).photos, uploading: Bindable(chrome).uploading,
                             newTerminalName: Bindable(chrome).newTerminalName)
        }
    }
}

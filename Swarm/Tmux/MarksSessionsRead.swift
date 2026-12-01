import SwiftUI

extension View {
    /// Marks the selected session read when opened and whenever it changes while open.
    func marksSessionsRead() -> some View { modifier(MarksSessionsRead()) }
}

private struct MarksSessionsRead: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .onChange(of: model.selectedID, initial: true) { old, new in
                if let old { model.sessions.markSeen(old) }
                if let new { model.sessions.markSeen(new) }
            }
            .onChange(of: model.selectedID.flatMap { model.session(id: $0)?.activity }) {
                if let id = model.selectedID { model.sessions.markSeen(id) }
            }
    }
}

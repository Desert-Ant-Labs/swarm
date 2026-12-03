import SwiftUI

extension View {
    /// Marks the sessions on screen read when opened and whenever they change while open.
    func marksSessionsRead() -> some View { modifier(MarksSessionsRead()) }
}

private struct MarksSessionsRead: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .onChange(of: model.sessionsOnScreen, initial: true) { old, new in
                for id in Set(old + new) { model.sessions.markSeen(id) }
            }
            .onChange(of: model.sessionsOnScreen.map { model.session(id: $0)?.activity }) {
                for id in model.sessionsOnScreen { model.sessions.markSeen(id) }
            }
    }
}

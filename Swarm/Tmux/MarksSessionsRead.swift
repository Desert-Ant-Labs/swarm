import SwiftUI

extension View {
    /// Marks the sessions on screen read when opened and whenever they change while open.
    func marksSessionsRead() -> some View { modifier(MarksSessionsRead()) }
}

private struct MarksSessionsRead: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: model.sessionsOnScreen, initial: true) { old, new in
                for id in new where !old.contains(id) || old == new { model.sessions.markSeen(id, opening: true) }
                for id in Set(old).subtracting(new) { model.sessions.markSeen(id) }
                // Left: its unread line goes, and the next visit starts from here.
                for id in Set(old).subtracting(new) { model.sessions.marks.readUpTo[id] = nil }
            }
            // Away from the app, the next look starts a new visit: coming back opens what's on screen again.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    for id in model.sessionsOnScreen { model.sessions.markSeen(id, opening: true) }
                } else {
                    model.sessions.marks.readUpTo = [:]
                }
            }
            // Read as it comes while you're looking, not while you're away from the app.
            .onChange(of: model.sessionsOnScreen.map { model.session(id: $0)?.activity }) {
                guard scenePhase == .active else { return }
                for id in model.sessionsOnScreen { model.sessions.markSeen(id) }
            }
    }
}

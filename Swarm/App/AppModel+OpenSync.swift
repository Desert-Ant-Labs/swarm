import Foundation
#if os(macOS)
import AppKit
#endif

/// The session open on one device opens on the others: the one opened last wins, through the
/// layout host's state log. A device follows only while you're away from it, or just back,
/// so a session never changes under you mid-use.
extension AppModel {
    /// How long after coming back to the app a session opened elsewhere is still followed: the
    /// next scan brings it in a few seconds after.
    private static let followWindow: TimeInterval = 15

    /// Whether this device follows sessions opened on another. On unless turned off in Settings.
    static var followsOpenSession: Bool {
        UserDefaults.standard.object(forKey: DefaultsKey.followOpenSession) as? Bool ?? true
    }

    /// A session focused here, chosen by you rather than restored or followed: the others follow it.
    func opened(_ id: String) {
        guard !isRestoringSelection, !followingOpen, session(id: id) != nil else { return }
        sessions.marks.shareOpen(id)
    }

    /// Opens the session another device opened last, if that came after the last one opened here.
    func followOpenSession() {
        let marks = sessions.marks
        guard Self.followsOpenSession, !marks.openHere, let id = marks.openSession,
              id != selectedID, session(id: id) != nil else { return }
        guard !inUse || Date.now.timeIntervalSince(activeSince) < Self.followWindow else { return }
        followingOpen = true
        defer { followingOpen = false }
        if let pane = layout.pane(showing: id) { layout.focus(pane.id) } else { selectedID = id }
        isSessionDrawerOpen = false
        marks.openHere = true
    }

    /// The app is in front: on the Mac, the active app, not only a visible window.
    private var inUse: Bool {
        #if os(macOS)
        isActive && NSApp.isActive
        #else
        isActive
        #endif
    }
}

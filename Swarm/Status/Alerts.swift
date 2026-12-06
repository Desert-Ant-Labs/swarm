import Foundation
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// Local notifications when a session starts waiting on you; tapping one opens the session.
/// On iPhone and iPad it also registers for the pushes your machines send while the app is away.
/// Both follow `NotifySettings`.
@MainActor
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()
    /// Opens a session, at the transcript entry the notification is about when it names one.
    var open: ((_ session: String, _ message: String?) -> Void)?
    /// The sessions on screen, which need no notification.
    var visible: () -> Set<String> = { [] }
    private var waiting: Set<String> = []
    private var primed = false
    /// Set for test launches, so no permission prompt holds the app inactive.
    var disabled = false

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        #if os(iOS)
        Push.shared.register()
        #endif
    }

    /// Notifies about sessions that just started needing you and removes notifications for answered ones.
    /// The first scan only records what's already waiting, so launch sends no burst of notifications.
    func update(_ sessions: [TmuxSession]) {
        guard !disabled else { return }
        let now = Set(sessions.filter { $0.state == .needsYou }.map(\.id))
        defer { waiting = now; primed = true }
        guard primed else { return }
        let settings = NotifySettings.shared
        for s in sessions where now.contains(s.id) && !waiting.contains(s.id) && !visible().contains(s.id) && settings.tellsNeedsYou(s.id) {
            let content = UNMutableNotificationContent()
            // Like a message from the session: its name, then what it asks.
            content.title = s.name
            content.body = s.screen.prompt?.question ?? "\(s.agent?.shortName ?? "It") is waiting for your answer."
            content.sound = settings.sound ? .default : nil
            content.threadIdentifier = s.id
            content.userInfo = ["session": s.id]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "needs-\(s.id)", content: content, trigger: nil))
        }
        let answered = waiting.subtracting(now).map { "needs-\($0)" }
        if !answered.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: answered) }
    }

    // The completion-handler forms, called back on the main thread: with the async forms, Swift
    // called the system's handler from a background thread once they returned, and UIKit's
    // assertion that it runs on the main thread ended the app when a notification was tapped.

    /// The app shows its own notifications while it's open; a push arriving then repeats what
    /// the list already shows, so it stays quiet.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let options: UNNotificationPresentationOptions = notification.request.trigger is UNPushNotificationTrigger ? [] : [.banner, .sound]
        nonisolated(unsafe) let completion = completionHandler
        DispatchQueue.main.async { completion(options) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let id = info["session"] as? String
        let message = info["message"] as? String
        nonisolated(unsafe) let completion = completionHandler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let id { Alerts.shared.open?(id, message) }
            }
            completion()
        }
    }
}

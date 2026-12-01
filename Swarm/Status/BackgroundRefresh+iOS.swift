import BackgroundTasks

/// Background app refresh, so the Live Activity and alerts don't show an old state.
/// The handler is the scene's `.backgroundTask(.appRefresh(…))`.
enum BackgroundRefresh {
    static let id = AppConfig.appID + ".refresh"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

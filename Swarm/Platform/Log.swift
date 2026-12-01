import os

/// The app's log categories, under its own subsystem, for Console.
extension Logger {
    static let scan = Logger(subsystem: AppConfig.appID, category: "scan")
    static let ssh = Logger(subsystem: AppConfig.appID, category: "ssh")
    static let screen = Logger(subsystem: AppConfig.appID, category: "screen")
    static let live = Logger(subsystem: AppConfig.appID, category: "live")
}

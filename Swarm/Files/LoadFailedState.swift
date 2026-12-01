import SwiftUI

/// A file or folder that didn't load: the error, and Try Again when possible.
struct LoadFailedState: View {
    let name: String
    let symbol: String
    let error: String
    /// "open", or "render" for a model made on the host.
    var verb = "open"
    var retry: (() async -> Void)?

    init(name: String, symbol: String, error: String, verb: String = "open", retry: (() async -> Void)? = nil) {
        self.name = name
        self.symbol = symbol
        self.error = error
        self.verb = verb
        self.retry = retry
    }

    var body: some View {
        EmptyState("Can't \(verb) \(name)", symbol: symbol, message: error) {
            if let retry {
                EmptyStateSecondaryButton(title: "Try Again", symbol: "arrow.clockwise") { Task { await retry() } }
            }
        }
    }
}

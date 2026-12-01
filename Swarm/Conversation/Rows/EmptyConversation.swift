import SwiftUI

/// Shown when the conversation can't be read, with the one useful next step.
struct EmptyConversation: View {
    /// What went wrong, in a line.
    var reason: String? = nil
    let openTerminal: () -> Void

    var body: some View {
        EmptyState("Can't read the conversation", symbol: "bubble.left.and.text.bubble.right", message: reason) {
            EmptyStateSecondaryButton(title: "Open Terminal", symbol: "apple.terminal", action: openTerminal)
        }
    }
}

/// A conversation that hasn't started: the agent is there, waiting for the first message.
struct NewConversation: View {
    let agent: String

    var body: some View {
        EmptyState("No messages yet", symbol: "bubble.left.and.bubble.right")
    }
}

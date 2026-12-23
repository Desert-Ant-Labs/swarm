import Foundation

/// How a chat's last turn ended, for an agent that records it (Desert Ant).
struct TurnEnd: Equatable, Sendable {
    /// Why a reply stopped before it was done.
    enum Stop: Equatable, Sendable {
        /// You stopped it.
        case interrupted
        /// The CLI stopped a model that kept writing the same words.
        case repeating(thinking: Bool)
        case failed
        /// It reached the most tokens a reply may have.
        case replyLimit
        /// The conversation filled the model's context.
        case contextFull
    }

    var stop: Stop?
    /// Whether the chat remembers the turn. One stopped before its answer is dropped, so undoing
    /// it would take out the turn before.
    var kept = true
}

/// What you can do with a chat's last turn, or the chat, by command.
enum TurnAction: Sendable { case retry, undo, newChat }

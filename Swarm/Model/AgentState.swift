import Foundation

/// What an agent in a session is doing; every screen reads state from here.
enum AgentState: Int, Comparable, Codable, Sendable {
    /// Waiting on you: a question or a permission prompt.
    case needsYou = 0
    /// Thinking or running tools.
    case working = 1
    /// Done and waiting for the next message.
    case idle = 2
    /// No agent: a plain shell or other program.
    case none = 3

    static func < (a: AgentState, b: AgentState) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .idle: "Idle"
        case .none: ""
        }
    }

}

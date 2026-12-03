import SwiftUI
import UniformTypeIdentifiers

/// A session dragged from the list to a pane. It travels as Swarm's own type and nothing else,
/// so terminals and text fields don't take it as text and a drop over them reaches the pane.
enum SessionDrag {
    static let type = UTType(exportedAs: "com.desertant.swarm.session")

    static func provider(_ id: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(Data(id.utf8), nil)
            return nil
        }
        return provider
    }

    /// Reads the session id from a drop, then hands it over on the main actor.
    static func load(_ provider: NSItemProvider, then done: @escaping @MainActor @Sendable (String) -> Void) {
        _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            guard let data, let id = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in done(id) }
        }
    }
}

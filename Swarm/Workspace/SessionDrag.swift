import SwiftUI
import UniformTypeIdentifiers
import os

/// A session dragged in the list, to reorder it or onto a group's header. It travels as Swarm's own
/// type, within this app only: the list's own reordering takes a drag that leaves the app for
/// something else, and terminals and text fields don't take it as text.
@MainActor
enum SessionDrag {
    nonisolated static let type = UTType(exportedAs: "com.desertant.swarm.session")

    /// The session the last drag from the list started with. A drop reads it from here: on the
    /// Mac the data written for the drag can come back empty.
    private static var current: String?

    static func provider(_ id: String) -> NSItemProvider {
        current = id
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(Data(id.utf8), nil)
            return nil
        }
        return provider
    }

    /// The dropped session, on the main actor: the drag this app started, else the drop's data.
    static func load(_ provider: NSItemProvider, then done: @escaping @MainActor @Sendable (String) -> Void) {
        if let id = current {
            current = nil
            done(id)
            return
        }
        _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
            guard let data, let id = String(data: data, encoding: .utf8) else {
                Logger.drag.error("a dropped session had no id: \(error?.localizedDescription ?? "no data", privacy: .public)")
                return
            }
            Task { @MainActor in done(id) }
        }
    }
}

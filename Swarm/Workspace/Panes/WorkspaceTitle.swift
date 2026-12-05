import SwiftUI

extension View {
    /// The window's title and subtitle: the focused session's name, its host and branch.
    func workspaceTitle(_ id: String?) -> some View { modifier(WorkspaceTitle(id: id)) }
}

private struct WorkspaceTitle: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: String?

    func body(content: Content) -> some View {
        let terminal = id.flatMap { model.terminals.existing($0) }
        content
            .navigationTitle(terminal?.sessionName ?? "")
            .navigationSubtitle([terminal?.host.name, terminal?.isShell == true ? "outside tmux" : id.flatMap { model.session(id: $0)?.branch }]
                .compactMap { $0 }.joined(separator: " · "))
    }
}

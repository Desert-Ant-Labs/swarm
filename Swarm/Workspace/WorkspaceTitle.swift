import SwiftUI

extension View {
    /// The window's title and subtitle: the focused session's name, its host and branch.
    func workspaceTitle(_ id: String?) -> some View { modifier(WorkspaceTitle(id: id)) }
}

private struct WorkspaceTitle: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.isRegularWidth) private var isRegularWidth
    let id: String?

    func body(content: Content) -> some View {
        let terminal = id.flatMap { model.terminals.existing($0) }
        let title = terminal?.sessionName ?? ""
        let subtitle = [terminal?.host.name, terminal?.isShell == true ? "no tmux" : id.flatMap { model.session(id: $0)?.branch }]
            .compactMap { $0 }.joined(separator: " · ")
        #if os(iOS)
        let tappable = id.map { model.session(id: $0) != nil } ?? false
        #else
        let tappable = false
        #endif
        content
            .navigationTitle(title)
            // The tappable title shows the subtitle itself; the system's showed under it again.
            .navigationSubtitle(tappable ? "" : subtitle)
            #if os(iOS)
            // Tapping the title opens the session's info: a tmux session has one, a shell doesn't.
            .toolbar {
                if tappable, let id {
                    ToolbarItem(placement: .title) {
                        Button { window.sessionInfo = id } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(title).font(.headline).lineLimit(1)
                                if !subtitle.isEmpty {
                                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .contentShape(Rectangle())
                            // At the leading edge, as the system's title sits there, except in a wide
                            // window: with the toolbar on the Duo's rail, the title moved to the middle.
                            .frame(maxWidth: isRegularWidth && !window.onRail ? nil : .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the session's name, tag and notifications")
                    }
                }
            }
            #endif
            .sheet(isPresented: Binding(get: { window.sessionInfo != nil }, set: { if !$0 { window.sessionInfo = nil } })) {
                if let shown = window.sessionInfo, let session = model.session(id: shown) {
                    SessionInfoSheet(session: session)
                }
            }
    }
}

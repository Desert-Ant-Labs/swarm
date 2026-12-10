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
        let identity = id.flatMap { model.sessions.identity(of: $0) }
        let terminal = id.flatMap { model.terminals.existing($0) }
        let title = identity?.name ?? terminal?.sessionName ?? ""
        let hostName = id.map { TmuxSession.host(ofID: $0) } ?? terminal?.host.name
        let subtitle = [hostName, terminal?.isShell == true ? "no tmux" : identity?.branch]
            .compactMap { $0 }.joined(separator: " · ")
        #if os(iOS)
        let tappable = identity != nil
        let centered = isRegularWidth && !window.onRail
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
                            VStack(alignment: centered ? .center : .leading, spacing: 0) {
                                Text(title).font(.headline).lineLimit(1)
                                if !subtitle.isEmpty {
                                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .contentShape(Rectangle())
                            // Centered in regular iPad navigation bars; leading-aligned on iPhone
                            // and when the toolbar moves onto the Duo's side rail.
                            .frame(maxWidth: centered ? nil : .infinity, alignment: centered ? .center : .leading)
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

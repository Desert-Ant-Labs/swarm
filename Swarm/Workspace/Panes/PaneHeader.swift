import SwiftUI

/// The name of the session a pane shows, which pane is focused, and a button to close the pane.
struct PaneHeader: View {
    @Environment(AppModel.self) private var model
    let pane: PaneLayout.Pane
    let focused: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(focused ? .primary : .secondary)
                .lineLimit(1)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.s)
            Button("Close Pane", systemImage: "xmark") {
                withAnimation(Motion.gentle) { model.closePane(pane.id) }
            }
            .labelStyle(.iconOnly)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
            .frame(width: Size.paneHeader, height: Size.paneHeader)
            .contentShape(Rectangle())
            .padding(.trailing, -Space.s)
            .help("Close Pane")
        }
        .padding(.horizontal, Space.m)
        .frame(height: Size.paneHeader)
        .background(background)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(focused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.hairline))
                .frame(height: focused ? 2 : 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private var terminal: TerminalSession? { pane.session.flatMap { model.terminals.existing($0) } }

    private var title: String {
        guard let id = pane.session else { return "New Pane" }
        return terminal?.sessionName ?? model.sessions.identity(of: id)?.name ?? model.shell(id: id)?.name ?? "Session"
    }

    /// From the session's identity, not the session, so a scan that changes only its screen leaves the header be.
    private var subtitle: String? {
        guard let id = pane.session, let terminal else { return nil }
        return [terminal.host.name, terminal.isShell ? "outside tmux" : model.sessions.identity(of: id)?.branch]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var background: Color {
        guard let id = pane.session, model.terminals.existing(id) != nil else { return Theme.canvas }
        return model.mode(for: id) == .terminal ? Theme.terminal : Theme.canvas
    }
}

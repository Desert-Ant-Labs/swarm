import SwiftUI

/// A shell outside tmux in the session list: its name, how long it has run, its host, and "temporary".
struct ShellRow: View {
    @Environment(AppModel.self) private var model
    let shell: AppShell

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs + 1) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(shell.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                if ended {
                    Text("Ended")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                } else {
                    AgeText(date: shell.created)
                }
            }
            HStack(spacing: Space.m) {
                Label(shell.host, systemImage: model.sessions.machines[shell.host]?.symbol ?? "macmini")
                Label("temporary", systemImage: "apple.terminal")
            }
            .metaLine()
        }
        .sidebarRowPadding()
        .accessibilityElement(children: .combine)
    }

    private var ended: Bool {
        if case .ended = model.terminals.existing(shell.id)?.state { return true }
        return false
    }
}

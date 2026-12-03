import SwiftUI

/// A shell outside tmux in the session list: its name, how long it has run, its host, and "shell".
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
                    TimelineView(.periodic(from: .now, by: 20)) { ctx in
                        Text(SessionRow.age(shell.created, now: ctx.date))
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
            }
            HStack(spacing: Space.m) {
                Label(shell.host, systemImage: model.sessions.machines[shell.host]?.symbol ?? "macmini")
                Label("shell", systemImage: "apple.terminal")
            }
            .labelStyle(MetaLabelStyle())
            .mono(11.5)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.top, Space.xxs)
        }
        .padding(.vertical, Space.m + Space.xxs)
        .padding(.horizontal, Space.l)
        #if os(iOS)
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .hoverEffect(.highlight)
        #endif
        .accessibilityElement(children: .combine)
    }

    private var ended: Bool {
        if case .ended = model.terminals.existing(shell.id)?.state { return true }
        return false
    }
}

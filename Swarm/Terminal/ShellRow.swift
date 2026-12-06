import SwiftUI

/// A shell outside tmux in the session list: its name, how long it has run, its host, and "no tmux".
struct ShellRow: View {
    @Environment(AppModel.self) private var model
    let shell: AppShell
    /// Opens the Tag sheet, from the icon or dot.
    var editTag: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs + 1) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(shell.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                if let icon = shell.icon {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(shell.tag.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                        .accessibilityLabel(shell.tag.map { "\($0.label) tag" } ?? "Tag")
                        .padding(Space.xs)
                        .contentShape(Rectangle())
                        .onTapGesture { editTag?() }
                        .padding(-Space.xs)
                        .accessibilityAddTraits(.isButton)
                } else if let tag = shell.tag {
                    NameDot(color: tag.color)
                        .padding(Space.xs)
                        .contentShape(Rectangle())
                        .onTapGesture { editTag?() }
                        .padding(-Space.xs)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                        .accessibilityLabel("\(tag.label) tag")
                        .accessibilityAddTraits(.isButton)
                }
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
                Label("no tmux", systemImage: "apple.terminal")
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

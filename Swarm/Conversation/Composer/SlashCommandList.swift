import SwiftUI

/// A key the composer's text field passes to the slash-command list while it shows.
/// A key the composer hands on: the arrows and Return for the slash-command list, and Shift-Tab,
/// which steps through a chat's modes as it does in the chat itself.
enum ComposerListKey { case up, down, pick, nextMode }

/// The slash commands that match the draft, and the one the arrow keys are on.
struct SlashCommandPicker: Equatable {
    private(set) var matches: [SlashCommand] = []
    private var index = 0

    /// Takes new matches; the arrow keys go back to the first when the commands listed change.
    mutating func update(_ found: [SlashCommand]) {
        guard found != matches else { return }
        if found.map(\.name) != matches.map(\.name) { index = 0 }
        matches = found
    }

    /// The command Tab or Return completes to.
    var highlighted: SlashCommand? {
        matches.isEmpty ? nil : matches[min(index, matches.count - 1)]
    }

    /// Up and Down move through the commands, wrapping at the ends.
    mutating func move(_ key: ComposerListKey) {
        let count = matches.count
        guard count > 0 else { return }
        let at = min(index, count - 1)
        switch key {
        case .up: index = (at + count - 1) % count
        case .down: index = (at + 1) % count
        case .pick, .nextMode: break
        }
    }
}

/// The matching slash commands over the composer's field, the highlighted one on a fill.
struct SlashCommandList: View {
    let picker: SlashCommandPicker
    let complete: (SlashCommand) -> Void

    var body: some View {
        let highlighted = picker.highlighted?.id
        VStack(alignment: .leading, spacing: 0) {
            ForEach(picker.matches) { command in
                Button { complete(command) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text("/" + command.name)
                            .font(ChatStyle.font(15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        if let tag = command.tag {
                            Text(tag)
                                .font(ChatStyle.font(11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Space.xs + 1)
                                .padding(.vertical, 1)
                                .background(Theme.fill, in: .capsule)
                                .fixedSize()
                        }
                        Text(command.detail)
                            .font(ChatStyle.font(14))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.s)
                    .background(command.id == highlighted ? Theme.fill : .clear, in: .rounded(Radius.s))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

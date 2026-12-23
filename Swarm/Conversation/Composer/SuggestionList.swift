import SwiftUI

/// A key the composer hands on: the arrows and Return for the list of suggestions, and Shift-Tab,
/// which steps through a chat's modes as it does in the chat itself.
enum ComposerListKey { case up, down, pick, nextMode }

/// Something the draft can be completed to: a slash command, or a file or section to attach.
struct ComposerSuggestion: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    var tag: String? = nil
    /// The draft once it's chosen.
    let draft: String

    init(id: String, title: String, detail: String, tag: String? = nil, draft: String) {
        (self.id, self.title, self.detail, self.tag, self.draft) = (id, title, detail, tag, draft)
    }

    init(_ command: SlashCommand) {
        self.init(id: command.id, title: "/" + command.name, detail: command.detail, tag: command.tag, draft: "/\(command.name) ")
    }
}

/// The suggestions for the draft, and the one the arrow keys are on.
struct SuggestionPicker: Equatable {
    private(set) var matches: [ComposerSuggestion] = []
    private var index = 0

    /// Takes new matches; the arrow keys go back to the first when the ones listed change.
    mutating func update(_ found: [ComposerSuggestion]) {
        guard found != matches else { return }
        if found.map(\.id) != matches.map(\.id) { index = 0 }
        matches = found
    }

    /// The suggestion Tab or Return completes to.
    var highlighted: ComposerSuggestion? {
        matches.isEmpty ? nil : matches[min(index, matches.count - 1)]
    }

    /// Up and Down move through them, wrapping at the ends.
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

/// The suggestions over the composer's field, the highlighted one on a fill.
struct SuggestionList: View {
    let picker: SuggestionPicker
    let complete: (ComposerSuggestion) -> Void

    var body: some View {
        let highlighted = picker.highlighted?.id
        VStack(alignment: .leading, spacing: 0) {
            ForEach(picker.matches) { item in
                Button { complete(item) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text(item.title)
                            .font(ChatStyle.font(15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        if let tag = item.tag {
                            Text(tag)
                                .font(ChatStyle.font(11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Space.xs + 1)
                                .padding(.vertical, 1)
                                .background(Theme.fill, in: .capsule)
                                .fixedSize()
                        }
                        Text(item.detail)
                            .font(ChatStyle.font(14))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.s)
                    .background(item.id == highlighted ? Theme.fill : .clear, in: .rounded(Radius.s))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

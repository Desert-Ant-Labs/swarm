import SwiftUI

struct PromptCard: View {
    let prompt: AgentPrompt
    /// An answer is on its way: choices wait, so a second tap can't send keys twice.
    var busy = false
    let choose: (AgentPrompt.Option) -> Void
    let cancel: () -> Void
    /// Back to the question before, when several are asked together.
    var back: (() -> Void)? = nil
    /// Submits text typed into the free-text row.
    var answer: ((AgentPrompt.Option, String) -> Void)? = nil
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.l)) {
            if let folder = prompt.folder {
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: "folder")
                        .foregroundStyle(Theme.attention)
                    VStack(alignment: .leading, spacing: ChatStyle.space(Space.xxs)) {
                        Text("Outside the session folder")
                            .font(ChatStyle.font(.footnote, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(folder)
                            .mono(ChatStyle.size(13))
                            .textSelection(.enabled).selectableTextTint()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(ChatStyle.space(Space.m))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.attention.opacity(0.08), in: RoundedRectangle.card)
            }
            if let edit = prompt.edit {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
                    Text(edit.file)
                        .font(ChatStyle.font(.footnote, weight: .semibold))
                        .foregroundStyle(.secondary)
                    DiffView(changes: edit.changes, fileName: edit.file)
                }
            }
            if let title = prompt.context.first {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
                    Text(title)
                        .font(ChatStyle.font(.footnote, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if prompt.context.count > 1 {
                        Text(prompt.context.dropFirst().joined(separator: "\n"))
                            .mono(ChatStyle.size(12))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled).selectableTextTint()
                            .padding(ChatStyle.space(Space.m))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.elevated, in: RoundedRectangle.card)
                    }
                }
            }
            if prompt.answers.isEmpty {
                InlineMarkdown(prompt.question)
                    .font(ChatStyle.font(17))
                    .lineSpacing(ChatStyle.space(Space.xxs))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).selectableTextTint()
            } else {
                review
            }

            if prompt.isScopedApproval {
                ScopedApprovalChoices(options: prompt.options, choose: choose)
            } else {
            VStack(spacing: ChatStyle.space(Space.s)) {
                ForEach(Array(prompt.options.enumerated()), id: \.offset) { index, option in
                    if option.isFreeText, answer != nil {
                        field(option)
                    } else {
                        Button {
                            Haptics.confirm()
                            choose(option)
                        } label: { row(option, recommended: index == (prompt.selected ?? 0)) }
                            .buttonStyle(RowPressStyle())
                    }
                }
            }
            }

            // A scoped approval's Decline is its Escape.
            if (prompt.canCancel && !prompt.isScopedApproval) || (prompt.canGoBack && back != nil) {
                HStack(spacing: ChatStyle.space(Space.xl)) {
                    if prompt.canGoBack, let back {
                        Button("Back", systemImage: "chevron.left") {
                            Haptics.tap()
                            back()
                        }
                    }
                    if prompt.canCancel, !prompt.isScopedApproval {
                        Button("Cancel") {
                            Haptics.tap()
                            cancel()
                        }
                    }
                }
                .font(ChatStyle.font(.footnote, weight: .medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, -ChatStyle.space(Space.xs))
            }
        }
        .padding(.top, ChatStyle.space(Space.xs))
        .disabled(busy)
        .opacity(busy ? 0.55 : 1)
        .animation(Motion.quick, value: busy)
    }

    /// The free-text row: a field to type your own answer, sent with Return.
    private func field(_ option: AgentPrompt.Option) -> some View {
        // Centered: a vertical text field's baseline doesn't line up with the key's.
        HStack(alignment: .center, spacing: ChatStyle.space(Space.m)) {
            Text(option.key)
                .font(ChatStyle.font(13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(width: ChatStyle.size(22), height: ChatStyle.size(22))
                .background(Theme.fill, in: Circle())
            TextField("Type something", text: $draft, axis: .vertical)
                .font(ChatStyle.font(16, weight: .medium))
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .onSubmit(submit)
            if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Send", systemImage: "arrow.up.circle.fill") {
                    Haptics.confirm()
                    submit()
                }
                    .labelStyle(.iconOnly)
                    .font(ChatStyle.font(20))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
        .padding(.vertical, ChatStyle.space(Space.m))
        .background(Theme.elevated, in: RoundedRectangle.card)
        .overlay {
            RoundedRectangle.card
                .strokeBorder(fieldFocused ? Theme.accent.opacity(0.55) : Color.primary.opacity(scheme == .dark ? 0.1 : 0.07),
                              lineWidth: fieldFocused ? 1 : 0.5)
        }
        .contentShape(RoundedRectangle.card)
        .onTapGesture { fieldFocused = true }
        .onAppear { if draft.isEmpty, let typed = option.typed { draft = typed } }
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let option = prompt.options.first(where: \.isFreeText) else { return }
        answer?(option, text)
        draft = ""
    }

    /// One choice: its key, the label, and what it means underneath.
    /// Each question asked, quiet, with the answer given under it.
    private var review: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Text(prompt.question)
                .font(ChatStyle.font(17, weight: .semibold))
            ForEach(Array(prompt.answers.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.xxs)) {
                    InlineMarkdown(item.question)
                        .font(ChatStyle.font(.subheadline))
                        .foregroundStyle(.secondary)
                    InlineMarkdown(item.answer)
                        .font(ChatStyle.font(17))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .lineSpacing(ChatStyle.space(Space.xxs))
        .textSelection(.enabled).selectableTextTint()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func keyLabel(for key: String) -> String {
        if key.hasPrefix("C-"), key.count == 3 { return "⌃" + key.dropFirst(2).uppercased() }
        if key.hasPrefix("M-"), key.count == 3 { return "⌥" + key.dropFirst(2).uppercased() }
        return key
    }

    private func row(_ option: AgentPrompt.Option, recommended: Bool) -> some View {
        let badge = Self.keyLabel(for: option.key)
        return HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.m)) {
            Text(badge)
                .font(ChatStyle.font(13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, badge.count > 1 ? 6 : 0)
                .frame(minWidth: ChatStyle.size(22), minHeight: ChatStyle.size(22))
                .background(Theme.fill, in: Capsule())
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 6 }
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
                // The outline marks Claude's suggestion, so its "(Recommended)" tag goes.
                HStack(spacing: ChatStyle.space(Space.xs)) {
                    Text(AnswersRow.withoutRecommended(option.label))
                        .font(ChatStyle.font(16, weight: .medium))
                        .foregroundStyle(.primary)
                    if option.isCurrent {
                        Image(systemName: "checkmark")
                            .font(ChatStyle.font(13, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("Current")
                    }
                }
                if let detail = option.detail {
                    Text(detail)
                        .font(ChatStyle.font(14))
                        .foregroundStyle(.secondary)
                        .lineSpacing(ChatStyle.space(Space.xxs))
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
        .padding(.vertical, ChatStyle.space(Space.m))
        .background(Theme.elevated, in: RoundedRectangle.card)
        .overlay {
            RoundedRectangle.card
                .strokeBorder(recommended ? Theme.accent.opacity(0.55) : Color.primary.opacity(scheme == .dark ? 0.1 : 0.07),
                              lineWidth: recommended ? 1 : 0.5)
        }
        .contentShape(RoundedRectangle.card)
    }
}

/// A scoped approval's choices with their weight: Allow Once first and filled; the ways to stop
/// asking, for the session, the project or the web, as quiet pills under it; then the whole
/// diff and Decline, kept small. One that can't be allowed for longer, such as a locked line or
/// a Git commit, says it needs your yes and offers no scopes.
struct ScopedApprovalChoices: View {
    let options: [AgentPrompt.Option]
    let choose: (AgentPrompt.Option) -> Void

    private func option(_ key: String) -> AgentPrompt.Option? { options.first { $0.key == key } }
    private var scopes: [AgentPrompt.Option] { ["a", "p", "w"].compactMap(option) }
    /// A locked line's approval, which the chat words as overriding the lock.
    private var locked: Bool { option("y")?.label.localizedCaseInsensitiveContains("lock") == true }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            if scopes.isEmpty {
                Label("Requires confirmation", systemImage: "lock.fill")
                    .font(ChatStyle.font(.footnote, weight: .semibold))
                    .foregroundStyle(Theme.warning)
                    .padding(.horizontal, ChatStyle.space(Space.s))
                    .padding(.vertical, ChatStyle.space(Space.xs))
                    .background(Theme.warning.opacity(0.12), in: Capsule())
            }
            if let yes = option("y") {
                Button { pick(yes) } label: {
                    HStack(spacing: ChatStyle.space(Space.s)) {
                        Text(locked ? "Override Lock Once" : "Allow Once").font(ChatStyle.font(16, weight: .semibold))
                        KeyCap(key: "y", onAccent: true)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: ChatStyle.size(44))
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accent, in: RoundedRectangle.card)
                    .contentShape(RoundedRectangle.card)
                }
                .buttonStyle(RowPressStyle())
                .help(yes.label)
            }
            if !scopes.isEmpty {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                    Text("Or stop asking")
                        .font(ChatStyle.font(.footnote))
                        .foregroundStyle(.secondary)
                    WrappingRow(spacing: ChatStyle.space(Space.s)) {
                        ForEach(scopes, id: \.key) { scope in
                            Button { pick(scope) } label: {
                                HStack(spacing: ChatStyle.space(Space.xs + Space.xxs)) {
                                    Image(systemName: Self.symbol(scope.key))
                                        .font(ChatStyle.font(13))
                                        .foregroundStyle(.secondary)
                                    Text(Self.title(scope))
                                        .font(ChatStyle.font(14, weight: .medium))
                                    KeyCap(key: scope.key)
                                }
                                .padding(.leading, ChatStyle.space(Space.m))
                                .padding(.trailing, ChatStyle.space(Space.s))
                                .frame(minHeight: ChatStyle.size(34))
                                .background(Theme.elevated, in: Capsule())
                                .overlay { Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5) }
                                .contentShape(Capsule())
                            }
                            .buttonStyle(RowPressStyle())
                            .help(scope.label)
                        }
                    }
                }
            }
            HStack(spacing: ChatStyle.space(Space.l)) {
                if let diff = option("d") {
                    Button { pick(diff) } label: { quiet("Full Diff", key: "d") }
                        .buttonStyle(.plain)
                        .help(diff.label)
                }
                Spacer(minLength: 0)
                if let no = option("n") {
                    Button { pick(no) } label: { quiet(locked ? "Keep Locked" : "Decline", key: "n") }
                        .buttonStyle(.plain)
                        .help(no.label)
                }
            }
            .padding(.top, -ChatStyle.space(Space.xxs))
        }
    }

    private func pick(_ option: AgentPrompt.Option) {
        option.key == "n" ? Haptics.tap() : Haptics.confirm()
        choose(option)
    }

    private func quiet(_ title: String, key: String) -> some View {
        HStack(spacing: ChatStyle.space(Space.xs + Space.xxs)) {
            Text(title).font(ChatStyle.font(14, weight: .medium))
            KeyCap(key: key)
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, ChatStyle.space(Space.xs))
        .contentShape(Rectangle())
    }

    /// The scope in a few words; the chat's own label, such as "Yes to notes.md for this
    /// session", shows as help.
    static func title(_ option: AgentPrompt.Option) -> String {
        switch option.key {
        case "a": "This Session"
        case "p": "This Project"
        case "w": "All Sites"
        default: option.label
        }
    }

    static func symbol(_ key: String) -> String {
        switch key {
        case "a": "clock"
        case "p": "folder"
        default: "globe"
        }
    }
}

/// The key that answers in the terminal, as a small cap beside a choice.
private struct KeyCap: View {
    let key: String
    var onAccent = false

    var body: some View {
        Text(key)
            .font(ChatStyle.font(11, weight: .semibold, design: .rounded))
            .foregroundStyle(onAccent ? AnyShapeStyle(Theme.onAccent.opacity(0.75)) : AnyShapeStyle(.tertiary))
            .frame(minWidth: ChatStyle.size(18), minHeight: ChatStyle.size(18))
            .background(onAccent ? AnyShapeStyle(Theme.onAccent.opacity(0.16)) : AnyShapeStyle(Theme.fill),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
    }
}

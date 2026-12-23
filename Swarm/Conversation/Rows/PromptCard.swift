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
        Group {
            if prompt.isScopedApproval {
                ScopedApproval(prompt: prompt, choose: choose)
            } else {
                questionCard
            }
        }
        .padding(.top, ChatStyle.space(Space.xs))
        .disabled(busy)
        .opacity(busy ? 0.55 : 1)
        .animation(Motion.quick, value: busy)
    }

    private var questionCard: some View {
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

            if prompt.canCancel || (prompt.canGoBack && back != nil) {
                HStack(spacing: ChatStyle.space(Space.xl)) {
                    if prompt.canGoBack, let back {
                        Button("Back", systemImage: "chevron.left") {
                            Haptics.tap()
                            back()
                        }
                    }
                    if prompt.canCancel {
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

/// A scoped approval, such as an edit or a page read: what the chat asks in a line with its
/// size, the change, Allow and Decline sized to their words, and the ways to stop asking in one quiet
/// line under them. One the chat always asks about, such as a locked line, a protected file or
/// a risky command, offers no scopes: it says so, shows the chat's warning, and words its
/// buttons as the chat does ("Edit once", "Run once"). Keys show on the Mac, where they answer
/// from the keyboard.
struct ScopedApproval: View {
    let prompt: AgentPrompt
    let choose: (AgentPrompt.Option) -> Void

    private func option(_ key: String) -> AgentPrompt.Option? { prompt.options.first { $0.key == key } }
    private var scopes: [AgentPrompt.Option] { ["a", "p", "w"].compactMap(option) }
    /// The chat asks each time, whatever's allowed: no way to stop it asking.
    private var forced: Bool { scopes.isEmpty }

    var body: some View {
        let heading = Self.heading(prompt.question)
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            if forced {
                Label("Requires confirmation", systemImage: "lock.fill")
                    .font(ChatStyle.font(.footnote, weight: .semibold))
                    .foregroundStyle(Theme.warning)
                    .padding(.horizontal, ChatStyle.space(Space.s))
                    .padding(.vertical, ChatStyle.space(Space.xs))
                    .background(Theme.warning.opacity(0.12), in: Capsule())
            }
            // One line of text at one size, so the title, its size and Full Diff share a baseline.
            HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.m)) {
                headingText(heading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).selectableTextTint()
                Spacer(minLength: 0)
                if let diff = option("d") {
                    Button { pick(diff) } label: { link("Full Diff", key: "d", padded: false) }
                        .buttonStyle(.plain)
                        .help(diff.label)
                }
            }
            .font(ChatStyle.font(15))
            ForEach(prompt.warnings, id: \.self) { warning in
                Label { Text(warning) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(ChatStyle.font(.footnote))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let folder = prompt.folder {
                Label { Text("Outside the session folder: \(folder)") } icon: { Image(systemName: "folder") }
                    .font(ChatStyle.font(.footnote))
                    .foregroundStyle(Theme.attention)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let edit = prompt.edit {
                DiffView(changes: edit.changes, fileName: edit.file, maxLines: 24)
            } else if prompt.context.count > 1 {
                Text(prompt.context.dropFirst().joined(separator: "\n"))
                    .mono(ChatStyle.size(12))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).selectableTextTint()
                    .padding(ChatStyle.space(Space.m))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.elevated, in: RoundedRectangle.card)
            }
            HStack(spacing: ChatStyle.space(Space.s)) {
                if let yes = option("y") { button(forced ? yes.label : "Allow", yes, prominent: true) }
                if let no = option("n") { button(forced ? no.label : "Decline", no, prominent: false) }
            }
            if !scopes.isEmpty {
                WrappingRow(spacing: ChatStyle.space(Space.m)) {
                    Text(Self.alwaysAllow(prompt.options))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, ChatStyle.space(Space.xxs))
                    ForEach(scopes, id: \.key) { scope in
                        Button { pick(scope) } label: { link(Self.title(scope), key: scope.key) }
                            .buttonStyle(.plain)
                            .help(scope.label)
                    }
                }
                .font(ChatStyle.font(14))
            }
        }
    }

    private func pick(_ option: AgentPrompt.Option) {
        option.key == "n" ? Haptics.tap() : Haptics.confirm()
        choose(option)
    }

    private func button(_ title: String, _ option: AgentPrompt.Option, prominent: Bool) -> some View {
        Button { pick(option) } label: {
            HStack(spacing: ChatStyle.space(Space.s)) {
                Text(title).font(ChatStyle.font(14, weight: .semibold))
                #if os(macOS)
                KeyCap(key: option.key, onAccent: prominent)
                #endif
            }
            .padding(.horizontal, ChatStyle.space(Space.l))
            .frame(minWidth: ChatStyle.size(88), minHeight: ChatStyle.size(36))
            .foregroundStyle(prominent ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
            .background(prominent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.fill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(RowPressStyle())
        .help(option.label)
    }

    private func link(_ title: String, key: String, padded: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.xs)) {
            Text(title).fontWeight(.medium)
            #if os(macOS)
            KeyCap(key: key)
            #endif
        }
        .foregroundStyle(Theme.accent)
        .padding(.vertical, padded ? ChatStyle.space(Space.xxs) : 0)
        .contentShape(Rectangle())
    }

    /// "**Edit post.md**  +3 -2 lines": the title in the chat's Markdown, its size quieter.
    private func headingText(_ heading: (title: String, size: String?)) -> Text {
        let title = Text(InlineMarkdown.attributed(heading.title) ?? AttributedString(heading.title)).fontWeight(.semibold)
        guard let size = heading.size else { return title }
        return Text("\(title)  \(Text(size).foregroundStyle(.secondary).monospacedDigit())")
    }

    /// "Always allow", or for a command the prefix a rule would cover: the session choice names it,
    /// "Yes to run:swift test for this session".
    nonisolated static func alwaysAllow(_ options: [AgentPrompt.Option]) -> String {
        let scope = options.lazy.compactMap { $0.label.firstMatch(of: #/^Yes to (.+) for this session$/#)?.output.1 }.first
        guard let scope, scope.hasPrefix("run:") else { return "Always allow" }
        return "Always allow \u{201C}\(scope.dropFirst(4))\u{201D}"
    }

    /// "Edit notes.md (+1 line)" as what it does and its size; a question without one is all title.
    nonisolated static func heading(_ question: String) -> (title: String, size: String?) {
        let q = question.trimmingCharacters(in: .whitespaces)
        guard q.hasSuffix(")"), let open = q.lastIndex(of: "("), open > q.startIndex else { return (q, nil) }
        let size = q[q.index(after: open)..<q.index(before: q.endIndex)]
        guard size.contains(where: \.isNumber) else { return (q, nil) }
        return (q[..<open].trimmingCharacters(in: .whitespaces), String(size))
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

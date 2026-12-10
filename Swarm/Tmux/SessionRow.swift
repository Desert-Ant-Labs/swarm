import SwiftUI

/// A session in the list: its name and tag, its state or age, a detail line only when something is new,
/// and its host and command. The age uses the last message or screen change, not tmux's activity.
/// Everything it shows comes in as values, not from the model, so it's Equatable and the list
/// skips the rows that didn't change.
struct SessionRow: View, Equatable {
    let session: TmuxSession
    var isUnread = false
    var isSelected = false
    var tag: SessionTag? = nil
    /// The SF Symbol chosen for the session, before its name.
    var icon: String? = nil
    /// The last message or screen change, for the age.
    var lastActive: Date
    var machineSymbol = "macmini"
    /// The ⌘-number that opens this row, shown over its age while ⌘ is held.
    var shortcut: Int? = nil
    /// Opens the Tag sheet, from the icon or dot.
    var editTag: (() -> Void)? = nil
    var headlineLines = 4

    /// Leaves out `editTag`: a closure can't be compared, and it only ever opens this session's sheet.
    nonisolated static func == (a: SessionRow, b: SessionRow) -> Bool {
        a.session == b.session && a.isUnread == b.isUnread && a.isSelected == b.isSelected
            && a.tag == b.tag && a.icon == b.icon && a.lastActive == b.lastActive && a.machineSymbol == b.machineSymbol
            && a.shortcut == b.shortcut && a.headlineLines == b.headlineLines
    }

    var body: some View {
        let state = session.state
        let fresh = isUnread || state == .needsYou || state == .working
        let detail = detailLine(state: state, fresh: fresh)

        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs + 1) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    SessionName(session: session, isSelected: isSelected)
                        .layoutPriority(1)
                    if let icon {
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tag.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                            .accessibilityLabel(tag.map { "\($0.label) tag" } ?? "Tag")
                            .padding(Space.xs)
                            .contentShape(Rectangle())
                            .onTapGesture { editTag?() }
                            .padding(-Space.xs)
                            .accessibilityAddTraits(.isButton)
                            .transition(.scale.combined(with: .opacity))
                    } else if let tag {
                        NameDot(color: tag.color)
                            .padding(Space.xs)
                            .contentShape(Rectangle())
                            .onTapGesture { editTag?() }
                            .padding(-Space.xs)
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                            .accessibilityLabel("\(tag.label) tag")
                            .accessibilityAddTraits(.isButton)
                            .transition(.scale.combined(with: .opacity))
                    }

                    Spacer(minLength: Space.s)
                    RowStateOrAge(state: state, lastActive: lastActive, shortcut: shortcut)
                }


                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(headlineLines)
                        .transition(.opacity)
                }

                HStack(spacing: Space.m) {
                    Label(session.hostLabel, systemImage: machineSymbol)
                    if let agent = session.agent {
                        Label { Text(agent.command) } icon: { agent.mark.view(size: 11) }
                    } else if !session.command.isEmpty {
                        Label(session.command, systemImage: "terminal")
                    }
                    if session.windows > 1 {
                        Label("\(session.windows)", systemImage: "square.on.square")
                    }
                }
                .metaLine()
            }
        }
        .sidebarRowPadding()
        .accessibilityElement(children: .combine)
    }

    /// The line under the name: the question when it needs you, a terminal job's latest
    /// output while it works, or the latest words when unread. Nil for a working agent.
    private func detailLine(state: AgentState, fresh: Bool) -> String? {
        switch state {
        case .needsYou:
            return session.screen.prompt?.question ?? session.screen.signIn?.message ?? state.label
        case .working:
            guard !session.isAgent else { return nil }
            return session.informativeHeadline
        case .idle, .none:
            guard isUnread else { return nil }
            return session.news
        }
    }

    static func age(_ date: Date, now: Date) -> String {
        let d = max(0, Int(now.timeIntervalSince(date)))
        if d < 60 { return "now" }
        if d < 3600 { return "\(d / 60)m" }
        if d < 86400 { return "\(d / 3600)h" }
        return "\(d / 86400)d"
    }
}

/// The row's state or age, with its ⌘-number over it while ⌘ is held. Its own view, so
/// holding ⌘ redraws these and not the list.
private struct RowStateOrAge: View {
    @Environment(AppModel.self) private var model
    @Environment(\.sidebarVisible) private var sidebarVisible
    let state: AgentState
    let lastActive: Date
    let shortcut: Int?

    var body: some View {
        let key = shortcut != nil && model.commandHeld ? shortcut : nil
        Group {
            if state == .working || state == .needsYou {
                StatusIndicator(state: state, running: sidebarVisible)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            } else {
                AgeText(date: lastActive)
                    .transition(.opacity)
            }
        }
        .opacity(key == nil ? 1 : 0)
        .overlay(alignment: .trailing) {
            if let key {
                KeyHint(text: "⌘\(key)")
                    .transition(.opacity)
            }
        }
    }
}

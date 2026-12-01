import SwiftUI

/// A session in the list: its name and tag, its state or age, a detail line only when something is new,
/// and its host and command. The age uses the last message or screen change, not tmux's activity.
struct SessionRow: View {
    @Environment(AppModel.self) private var model
    let session: TmuxSession
    let isOpen: Bool
    var isUnread = false
    var isSelected = false
    var tag: SessionTag? = nil
    /// The SF Symbol chosen for the session, before its name.
    var icon: String? = nil
    /// The ⌘-number that opens this row, shown over its age while ⌘ is held.
    var shortcut: Int? = nil
    /// Opens the Tag sheet, from the icon or dot.
    var editTag: (() -> Void)? = nil
    var headlineLines = 4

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
                            .foregroundStyle(tag?.color ?? Color.secondary)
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
                    Group {
                        if state == .working || state == .needsYou {
                            StatusIndicator(state: state)
                                .transition(.opacity.combined(with: .scale(scale: 0.6)))
                        } else {
                            TimelineView(.periodic(from: .now, by: 20)) { ctx in
                                Text(Self.age(model.sessions.lastActive(session), now: ctx.date))
                                    .font(.subheadline)
                                    .foregroundStyle(.tertiary)
                                    .monospacedDigit()
                                    .fixedSize()
                            }
                            .transition(.opacity)
                        }
                    }
                    .opacity(shortcut == nil ? 1 : 0)
                    .overlay(alignment: .trailing) {
                        if let shortcut {
                            KeyHint(text: "⌘\(shortcut)")
                                .transition(.opacity)
                        }
                    }
                }


                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(headlineLines)
                        .transition(.opacity)
                }

                HStack(spacing: Space.m) {
                    Label(session.hostLabel, systemImage: model.sessions.machines[session.host]?.symbol ?? "macmini")
                    if let agent = session.agent {
                        Label { Text(agent.command) } icon: { agent.mark.view(size: 11) }
                    } else if !session.command.isEmpty {
                        Label(session.command, systemImage: "terminal")
                    }
                    if session.windows > 1 {
                        Label("\(session.windows)", systemImage: "square.on.square")
                    }
                }
                .labelStyle(MetaLabelStyle())
                .mono(11.5)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .padding(.top, Space.xxs)
            }
        }
        .padding(.vertical, Space.m + Space.xxs)
        .padding(.horizontal, Space.l)
        #if os(iOS)
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .hoverEffect(.highlight)
        #endif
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
            return session.informativeHeadline
        }
    }

    /// A key that changes when the list should animate: rows, state, unread, title.
    @MainActor static func animationKey(of sessions: [TmuxSession], model: AppModel) -> [String] {
        sessions.map { "\($0.id)|\($0.state.rawValue)|\(model.sessions.isUnread($0))|\($0.title ?? "")" }
    }

    static func age(_ date: Date, now: Date) -> String {
        let d = max(0, Int(now.timeIntervalSince(date)))
        if d < 60 { return "now" }
        if d < 3600 { return "\(d / 60)m" }
        if d < 86400 { return "\(d / 3600)h" }
        return "\(d / 86400)d"
    }
}

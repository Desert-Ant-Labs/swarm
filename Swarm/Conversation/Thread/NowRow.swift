import SwiftUI

/// What the agent is doing right now, under the thread while it works: the step or thought in
/// words, the command it runs or the end of its thought, and the turn's time, tokens and step.
/// When it goes quiet while thinking or writing, it says so and offers its terminal.
struct NowRow: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let activity = TurnActivity.make(blocks: conversation.blocks, status: conversation.status)
            let quiet = context.date.timeIntervalSince(max(conversation.movedAt, activity.since ?? .distantPast))
            if !activity.isStep, quiet >= TurnActivity.quietAfter {
                QuietCard(activity: activity, quiet: quiet, now: context.date, agent: conversation.agent.shortName,
                          showTerminal: { withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal } },
                          interrupt: { Task { await conversation.press("Escape") } })
            } else {
                Live(activity: activity, now: context.date, agent: conversation.agent.shortName)
            }
        }
    }

    /// The meta line's parts: the turn's time when it differs from the row's own, tokens, steps.
    static func facts(_ activity: TurnActivity, now: Date) -> [String] {
        var parts: [String] = []
        if let start = activity.turnStart, abs((activity.since ?? start).timeIntervalSince(start)) >= 2 {
            parts.append("Turn \(TurnActivity.elapsed(now.timeIntervalSince(start)))")
        }
        if let tokens = activity.tokens { parts.append(tokens) }
        if activity.isStep { parts.append("Step \(activity.steps)") } else if activity.steps > 0 {
            parts.append(activity.steps == 1 ? "1 step" : "\(activity.steps) steps")
        }
        return parts
    }

    private struct Live: View {
        let activity: TurnActivity
        let now: Date
        let agent: String
        /// The newest thought shows its end in two lines; a tap shows all of it.
        @State private var showsWholeThought = false

        var body: some View {
            let elapsed = activity.since.map { TurnActivity.elapsed(now.timeIntervalSince($0)) }
            VStack(alignment: .leading, spacing: ChatStyle.space(5)) {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    StatusIndicator(state: .working, size: ChatStyle.size(13), running: true)
                        .frame(width: ChatStyle.size(16))
                    Text(activity.title)
                        .font(ChatStyle.font(14, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .contentTransition(.opacity)
                        .animation(Motion.quick, value: activity.title)
                    Spacer(minLength: Space.s)
                    if let elapsed {
                        Text(elapsed)
                            .font(ChatStyle.font(12.5))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Group {
                    if case .command(let line) = activity.detail {
                        Text(line)
                            .mono(ChatStyle.codeSize(12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, ChatStyle.space(Space.s))
                            .padding(.vertical, ChatStyle.space(Space.xs))
                            .background(Theme.surface, in: RoundedRectangle.rounded(8))
                    }
                    if let thought = activity.thought {
                        // Closed, it keeps the thought's end: the newest part says what comes next.
                        Text(thought.full)
                            .font(ChatStyle.font(13))
                            .foregroundStyle(.secondary)
                            .lineLimit(showsWholeThought ? nil : 2)
                            .truncationMode(.head)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(Motion.quick) { showsWholeThought.toggle() } }
                    }
                }
                .padding(.leading, ChatStyle.space(Space.xl))
                let facts = NowRow.facts(activity, now: now)
                if !facts.isEmpty {
                    Text(facts.joined(separator: "  ·  "))
                        .font(ChatStyle.font(11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.leading, ChatStyle.space(Space.xl))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(agent): \(activity.title)\(elapsed.map { ", \($0)" } ?? "")")
        }
    }

    /// The row gone quiet: the same layout, dimmed, with a clock for the spinner and quiet
    /// ways to look at the terminal or stop the agent.
    private struct QuietCard: View {
        let activity: TurnActivity
        let quiet: TimeInterval
        let now: Date
        let agent: String
        let showTerminal: () -> Void
        let interrupt: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: ChatStyle.space(5)) {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: "clock")
                        .font(ChatStyle.font(12.5))
                        .frame(width: ChatStyle.size(16))
                    Text("Nothing new for \(TurnActivity.elapsed(quiet))")
                        .font(ChatStyle.font(14, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: Space.s)
                    if let start = activity.turnStart {
                        Text(TurnActivity.elapsed(now.timeIntervalSince(start)))
                            .font(ChatStyle.font(12.5))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(.secondary)
                Text("\(agent) was \(activity.phase == .writing ? "writing" : "thinking"). No tokens or output since \(now.addingTimeInterval(-quiet).formatted(date: .omitted, time: .standard)).")
                    .font(ChatStyle.font(13))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, ChatStyle.space(Space.xl))
                HStack(spacing: ChatStyle.space(Space.l)) {
                    Button("Show Terminal", action: showTerminal)
                    Button("Interrupt", action: interrupt)
                }
                .buttonStyle(.plain)
                .font(ChatStyle.font(12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(minHeight: ChatStyle.size(28))
                .padding(.leading, ChatStyle.space(Space.xl))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }
}

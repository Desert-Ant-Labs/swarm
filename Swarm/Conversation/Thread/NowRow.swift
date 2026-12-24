import SwiftUI

/// What the agent is doing right now, under the thread while it works, in two lines: the step in
/// words with the turn's time, and the command it runs or the last thing it thought. A tap opens
/// the whole thought, with the turn's tokens and steps.
/// When it goes quiet while thinking or writing, it says so and offers its terminal.
struct NowRow: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        // Worked out when the thread or the status changes; each second only moves the clock.
        let activity = TurnActivity.make(blocks: conversation.blocks, status: conversation.status,
                                         sentAt: conversation.pending.last { !$0.queued }?.sentAt,
                                         oneWord: conversation.agent.namesStepsInOneWord)
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let quiet = context.date.timeIntervalSince(max(conversation.movedAt, activity.since ?? .distantPast))
            if conversation.stopping {
                Live(activity: stopping(activity), now: context.date, agent: conversation.agent.shortName)
            } else if !activity.isStep, quiet >= (activity.named ? TurnActivity.quietAfterNamed : TurnActivity.quietAfter) {
                QuietCard(activity: activity, quiet: quiet, now: context.date, agent: conversation.agent.shortName,
                          showTerminal: { withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal } },
                          interrupt: { Task { await conversation.interrupt() } })
            } else {
                Live(activity: activity, now: context.date, agent: conversation.agent.shortName,
                     progress: conversation.status.flatMap(TurnActivity.fraction),
                     progressDetail: conversation.status.flatMap(TurnActivity.progressDetail))
            }
        }
    }

    /// The activity once Stop was tapped, from that moment on.
    private func stopping(_ activity: TurnActivity) -> TurnActivity {
        var next = activity
        next.title = "Stopping"
        next.detail = nil
        return next
    }

    /// How far the lines under the title sit in: the icon's column and the gap after it, so
    /// they start where the title does at every text size.
    static var indent: CGFloat { iconWidth + ChatStyle.space(Space.s) }
    static var iconWidth: CGFloat { ChatStyle.size(16) }

    /// The turn's tokens and steps, shown with the whole thought.
    static func facts(_ activity: TurnActivity, now: Date) -> [String] {
        var parts: [String] = []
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
        /// How far a step with a known end has come, such as a download, and its percentage
        /// and size in words: the ring fills, and the first line says it.
        var progress: Double?
        var progressDetail: String?
        @State private var open = false
        /// Set once there was a second line: its room stays, so the thread above keeps still
        /// as lines come and go.
        @State private var hasDetail = false

        private var command: String? { if case .command(let line) = activity.detail { line } else { nil } }

        var body: some View {
            // One clock: the turn's, which only counts up; the phase's when the turn began
            // before the thread's loaded tail.
            let elapsed = (activity.turnStart ?? activity.since).map { TurnActivity.elapsed(now.timeIntervalSince($0)) }
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    StatusIndicator(state: .working, size: ChatStyle.size(13), running: true, progress: progress)
                        .frame(width: NowRow.iconWidth)
                    Text(activity.title)
                        .font(ChatStyle.font(14, weight: .medium))
                        .truncationMode(.middle)
                        .contentTransition(.opacity)
                    Text([elapsed, progressDetail].compactMap { $0 }.joined(separator: " · "))
                        .font(ChatStyle.font(12.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                    if activity.thought != nil {
                        Image(systemName: "chevron.right")
                            .font(ChatStyle.font(11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                Group {
                    if open, let thought = activity.thought { whole(thought.full) } else { latest }
                }
                .font(ChatStyle.font(13))
                .foregroundStyle(.secondary)
                .padding(.leading, NowRow.indent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if activity.thought != nil { withAnimation(Motion.quick) { open.toggle() } } }
            .animation(Motion.quick, value: activity.title)
            .animation(Motion.quick, value: activity.thought?.latest)
            .onChange(of: command != nil || activity.thought != nil, initial: true) { _, has in if has { hasDetail = true } }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(agent): \(activity.title)\(elapsed.map { ", \($0)" } ?? "")")
            .accessibilityHint(activity.thought == nil ? "" : open ? "Shows the latest line" : "Shows the whole thought")
        }

        /// The command that runs, else the last sentence of the thought, in the room of two lines.
        @ViewBuilder private var latest: some View {
            if hasDetail {
                ZStack(alignment: .topLeading) {
                    Text(verbatim: " ").lineLimit(2, reservesSpace: true).hidden()
                    if let command {
                        Text(command).mono(ChatStyle.codeSize(12)).lineLimit(1).truncationMode(.middle)
                    } else if let thought = activity.thought {
                        InlineMarkdown(thought.latest).lineLimit(2).id(thought.latest).transition(.opacity)
                    }
                }
            }
        }

        private func whole(_ thought: String) -> some View {
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                let facts = NowRow.facts(activity, now: now)
                if !facts.isEmpty {
                    Text(facts.joined(separator: " · ")).font(ChatStyle.font(12.5)).monospacedDigit()
                }
                if let command {
                    Text(command).mono(ChatStyle.codeSize(12)).fixedSize(horizontal: false, vertical: true)
                }
                InlineMarkdown(thought).fixedSize(horizontal: false, vertical: true)
            }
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
                        .frame(width: NowRow.iconWidth)
                    Text("Nothing new")
                        .font(ChatStyle.font(14, weight: .medium))
                        .lineLimit(1)
                    if let start = activity.turnStart ?? activity.since {
                        Text(TurnActivity.elapsed(now.timeIntervalSince(start)))
                            .font(ChatStyle.font(12.5))
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                Text("\(agent) was \(activity.phase == .writing ? "writing" : "thinking"). No tokens or output since \(now.addingTimeInterval(-quiet).formatted(date: .omitted, time: .standard)).")
                    .font(ChatStyle.font(13))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, NowRow.indent)
                HStack(spacing: ChatStyle.space(Space.l)) {
                    Button("Show Terminal", action: showTerminal)
                    Button("Interrupt", action: interrupt)
                }
                .buttonStyle(.plain)
                .font(ChatStyle.font(12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(minHeight: ChatStyle.size(28))
                .padding(.leading, NowRow.indent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }
}

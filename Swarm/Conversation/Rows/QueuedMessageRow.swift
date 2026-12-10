import SwiftUI

/// A message sent from here that the agent hasn't taken up yet.
/// Tapping twice interrupts the agent so it reads this next. Right-click or long-press sends it now
/// or takes it back; on iPhone and iPad, swiping left takes it back.
struct QueuedMessageRow: View {
    let message: PendingMessage
    let conversation: Conversation
    /// Whether the agent is working.
    let working: Bool
    /// Waiting its turn: sent while the agent was working, and it still is (or another queued
    /// message is interrupting it now).
    private var waits: Bool { (working || conversation.sendingQueued) && message.queued }
    /// This specific message is being sent now.
    private var sending: Bool { conversation.sendingQueuedID == message.id }
    /// The message tapped once; a second tap sends it now.
    @Binding var sendNow: PendingMessage?

    var body: some View {
        VStack(alignment: .trailing, spacing: ChatStyle.space(Space.xs)) {
            UserBubble(text: message.text, host: conversation.host, segments: conversation.segments)
                .environment(\.textSelectable, false)
                .environment(\.imagesUseMessageMenu, true)
                .opacity(waits && !sending ? 0.55 : 1)
                .animation(Motion.quick, value: sending)
            if sending {
                HStack(spacing: ChatStyle.space(Space.xs)) {
                    Loading(size: .small)
                    Text("Sending")
                }
                .font(ChatStyle.font(.caption, weight: .medium))
                .foregroundStyle(.secondary)
                .transition(.opacity)
            } else if waits {
                let armed = sendNow == message
                Label(armed ? "Tap again to send now" : "Queued",
                      systemImage: armed ? "arrow.up.circle" : "clock")
                    .font(ChatStyle.font(.caption, weight: armed ? .medium : .regular))
                    .foregroundStyle(armed ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .contentTransition(.opacity)
                    .animation(Motion.quick, value: armed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .contentShape(Rectangle())
        .menu {
            var items = MessageCopy.items(message.text)
            if waits, !conversation.sendingQueued {
                items.append(MenuAction("Send Now", symbol: "arrow.up.circle") {
                    Task { await conversation.sendQueuedNow(message) }
                })
            }
            items.append(MenuAction("Delete", symbol: "trash", destructive: true) { delete() })
            if conversation.pending.count > 1 {
                items.append(MenuAction("Delete All Queued", symbol: "trash", destructive: true) {
                    Task { await conversation.deleteQueued() }
                })
            }
            return items
        }
        #if os(iOS)
        .swipeToDelete(action: delete)
        #endif
        .onTapGesture {
            guard waits, !conversation.sendingQueued else { return }
            if sendNow == message {
                sendNow = nil
                Task { await conversation.sendQueuedNow(message) }
            } else {
                sendNow = message
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    if sendNow == message { sendNow = nil }
                }
            }
        }
    }

    private func delete() {
        Task { await conversation.deleteQueued(message) }
    }
}

#if os(iOS)
/// Swipe left to delete, as in Messages: a red trash shows behind the row as it slides,
/// and letting go past the threshold deletes it.
private struct SwipeToDelete: ViewModifier {
    let action: () -> Void
    @State private var offset: CGFloat = 0
    private static let threshold: CGFloat = 90

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .trailing) {
                Image(systemName: "trash.fill")
                    .font(ChatStyle.font(17, weight: .semibold))
                    .foregroundStyle(Theme.onDestructive)
                    .frame(width: ChatStyle.control, height: ChatStyle.control)
                    .background(Theme.destructive, in: Circle())
                    .scaleEffect(min(1, -offset / Self.threshold))
                    .opacity(offset < -12 ? 1 : 0)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { g in
                        guard abs(g.translation.width) > abs(g.translation.height) * 1.5 else { return }
                        offset = min(0, g.translation.width)
                    }
                    .onEnded { g in
                        if offset < -Self.threshold {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            withAnimation(Motion.quick) { offset = -600 }
                            action()
                        } else {
                            withAnimation(Motion.gentle) { offset = 0 }
                        }
                    }
            )
    }
}

extension View {
    func swipeToDelete(action: @escaping () -> Void) -> some View { modifier(SwipeToDelete(action: action)) }
}
#endif

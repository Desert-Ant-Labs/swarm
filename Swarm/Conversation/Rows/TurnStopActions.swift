import SwiftUI

/// What to do about a reply that stopped early, under the line that says why.
struct TurnStopActions: View {
    let stop: TurnEnd.Stop
    let conversation: Conversation

    var body: some View {
        HStack(spacing: ChatStyle.space(Space.s)) {
            switch stop {
            case .interrupted, .failed, .repeating(thinking: false):
                retry
            case .repeating(thinking: true):
                retry
                Button("Try Without Thinking", systemImage: "bolt") {
                    act {
                        await conversation.change(.thinking(false))
                        await conversation.perform(.retry)
                    }
                }
            case .replyLimit:
                Button("Continue", systemImage: "arrow.right") { act { try? await conversation.send("Continue.") } }
            case .contextFull:
                Button("Compact", systemImage: "rectangle.compress.vertical") { act { await conversation.change(.compact) } }
                Button("New Chat", systemImage: "square.and.pencil") { act { await conversation.perform(.newChat) } }
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(.primary)
        .font(ChatStyle.font(.subheadline))
        .frame(maxWidth: .infinity)
    }

    private var retry: some View {
        Button("Try Again", systemImage: "arrow.clockwise") { act { await conversation.perform(.retry) } }
    }

    private func act(_ work: @escaping () async -> Void) {
        Haptics.confirm()
        Task { await work() }
    }
}

import SwiftUI

/// Shown when the conversation can't be read, with the one useful next step.
struct EmptyConversation: View {
    /// What went wrong, in a line.
    var reason: String? = nil
    let openTerminal: () -> Void

    var body: some View {
        EmptyState("Can't read the conversation", symbol: "bubble.left.and.text.bubble.right", message: reason) {
            EmptyStateSecondaryButton(title: "Open Terminal", symbol: "apple.terminal", action: openTerminal)
        }
    }
}

/// A conversation that hasn't started: things to start with, for an agent that has them.
struct NewConversation: View {
    let conversation: Conversation
    @Environment(AppModel.self) private var model
    @State private var choosingFolder = false
    @State private var hasPastChats = false

    var body: some View {
        let settings = conversation.chatSettings
        let starters = ChatStarter.starters(skills: Set(conversation.slashCommands.map(\.name)), settings: settings)
        let needsFolder = conversation.hasChatSettings && settings.hasFolder == false
        Group {
            if starters.isEmpty, !needsFolder, !hasPastChats {
                EmptyState("No messages yet", symbol: "bubble.left.and.bubble.right")
            } else {
                // With the keyboard up on a phone the titles alone still fit.
                ViewThatFits(in: .vertical) {
                    list(starters, needsFolder: needsFolder)
                    list(starters, needsFolder: needsFolder, compact: true)
                    Color.clear
                }
            }
        }
        .task { conversation.refreshCommands() }
        .task(id: conversation.takes("sessions")) {
            guard conversation.takes("sessions") else { return }
            let found = await conversation.pastChats()?.isEmpty == false
            withAnimation(Motion.gentle) { hasPastChats = found }
        }
        .sheet(isPresented: $choosingFolder) {
            WorkingFolderSheet(conversation: conversation, host: conversation.host, home: conversation.homeFolder)
                #if os(iOS)
                .presentationDetents([.medium])
                #endif
        }
    }

    private func list(_ starters: [ChatStarter], needsFolder: Bool, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(compact ? Space.s : Space.l)) {
            Text("Ask anything, or start here")
                .font(ChatStyle.font(.title3, weight: .semibold))
                .padding(.horizontal, ChatStyle.space(Space.m))
            VStack(spacing: 0) {
                if needsFolder {
                    row("Choose a folder", "So the model can read and edit your files", symbol: "folder", compact: compact) { choosingFolder = true }
                }
                ForEach(starters) { starter in
                    row(starter.title, starter.detail, symbol: starter.symbol, compact: compact) {
                        conversation.replyWith = ReplyMaterial(kind: .draft(starter.draft))
                    }
                }
                if hasPastChats {
                    row("Continue a past chat", "Pick up where you left off", symbol: "clock.arrow.circlepath", compact: compact) {
                        conversation.sheet = .pastChats
                    }
                }
            }
        }
        .frame(maxWidth: ChatStyle.space(380))
        .padding(.horizontal, ChatStyle.space(Space.l))
        .padding(.vertical, ChatStyle.space(compact ? 0 : Space.l))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ title: String, _ detail: String, symbol: String, compact: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: ChatStyle.space(Space.m)) {
                Image(systemName: symbol)
                    .font(ChatStyle.font(17))
                    .foregroundStyle(.secondary)
                    .frame(width: ChatStyle.size(28))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(ChatStyle.font(.body, weight: .medium))
                    if !compact { Text(detail).font(ChatStyle.font(.subheadline)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ChatStyle.space(Space.m))
            .padding(.vertical, ChatStyle.space(compact ? Space.s : Space.sm))
            .contentShape(.rounded(Radius.m))
        }
        .buttonStyle(StarterButtonStyle())
    }
}

/// A row that takes a fill under the pointer or the finger.
private struct StarterButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed || hovering ? Theme.fill : .clear, in: .rounded(Radius.m))
            .onHover { hovering = $0 }
            .animation(Motion.quick, value: hovering)
    }
}

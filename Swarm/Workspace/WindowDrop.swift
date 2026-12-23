import SwiftUI

/// Takes images dropped anywhere in the window, over the list or a panel too, into the session it
/// shows: a chat attaches them to the next message, a terminal gets their paths typed.
struct WindowDrop: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window

    func body(content: Content) -> some View {
        content.takesDrops(isEnabled: window.selectedID != nil, targeted: { window.dropOverWindow = $0 }, take: take)
    }

    private func take(_ providers: [NSItemProvider]) {
        guard let id = window.selectedID else { return }
        if model.mode(for: id) == .conversation,
           let conversation = model.existingConversation(id: id, identity: model.sessions.identity(of: id)) {
            conversation.dropped += providers
            return
        }
        guard let terminal = model.terminals.existing(id) else { return }
        Task {
            for provider in providers {
                switch await DroppedItem.read(provider) {
                case .image(let image): await terminal.pasteImage(image)
                case .file(let url):
                    let path = terminal.host.isThisMac ? url.path
                        : try? await ComposerAttachments.upload(.file(url), to: terminal.host)
                    if let path { terminal.send(ComposerDraft.droppedPaths([path]) + " ") } else { Haptics.error() }
                case nil: Haptics.error()
                }
            }
        }
    }
}

/// Over a session while something it takes is dragged over the window: where it goes when let go.
struct DropHint: View {
    @Environment(WindowState.self) private var window
    var title: LocalizedStringKey = "Drop to Attach"

    var body: some View {
        ZStack {
            if window.isDropTarget {
                Theme.canvas.opacity(0.85).ignoresSafeArea()
                Label(title, systemImage: "paperclip")
                    .font(.headline)
                    .padding(.horizontal, Space.gutter)
                    .padding(.vertical, Space.row)
                    .glassEffect(in: .capsule)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(Motion.quick, value: window.isDropTarget)
        .allowsHitTesting(false)
    }
}

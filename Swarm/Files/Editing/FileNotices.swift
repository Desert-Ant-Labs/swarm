import SwiftUI

extension EnvironmentValues {
    /// The chat whose files a pane shows, whose edits and locks the pane follows.
    @Entry var fileChat: Conversation? = nil
}

/// What happened to the open file on its host, over the text: a change that came in, with Undo,
/// or one that clashes with yours, with the choice between them.
struct FileNotice: View {
    let doc: RemoteDocument
    /// The agent that made the change, when it was at work.
    let changedBy: String?
    let show: () -> Void
    @State private var undoFailed = false

    var body: some View {
        HStack(spacing: Space.s) {
            if doc.conflict {
                Menu("You and \(changedBy ?? doc.host.name) changed the same lines", systemImage: "exclamationmark.triangle") {
                    Button("Keep Mine") { Task { await doc.save(force: true) } }
                    Button("Use Theirs") { Task { await doc.takeTheirs() } }
                }
                .menuStyle(.button)
            } else if let change = doc.hostChange {
                Button(undoFailed ? "You've edited these lines since" : change.summary(by: changedBy, on: doc.host.name),
                       systemImage: "pencil.line", action: show)
                    .help("Show the Change")
                if !undoFailed {
                    Button("Undo") {
                        Haptics.tap()
                        Task { undoFailed = await !doc.undoHostChange() }
                    }
                }
                Button("Keep the Change", systemImage: "xmark") { doc.keepHostChange() }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .help("Keep the Change")
            }
        }
        .buttonStyle(.glass)
        .font(.subheadline)
        .lineLimit(1)
        .padding(.top, Space.s)
        .padding(.horizontal, Space.m)
        .transition(.move(edge: .top).combined(with: .opacity))
        .onChange(of: doc.hostChange) { undoFailed = false }
    }
}

/// A change to a file as a diff, in a sheet.
struct ChangeSheet: View {
    let title: String
    let name: String
    let change: ToolCall.Change
    /// The sheet's own action, such as Undo or Restore, with its title.
    var action: (title: String, run: () -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                DiffView(changes: [change], fileName: name, maxLines: 2000)
                    .padding(Space.l)
            }
            .documentBackground()
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if let action {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action.title) { action.run(); dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { ConfirmButton("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 720, minHeight: 420, idealHeight: 640)
        #endif
    }
}

/// A locked block's mark in the margin: what the lock does, and Unlock.
struct LockMark: View {
    /// Narrow enough to sit in the column's margin beside the block's tint.
    static let width: CGFloat = 12
    let lock: LineLock
    let unlock: () -> Void

    var body: some View {
        Menu {
            Section(lock.inline ? "Locked in the File" : "Locked") {
                Text("The chat asks before changing this text. It can write around it, and the lock moves with the text.")
            }
            if !lock.inline {
                Button("Unlock", systemImage: "lock.open", action: unlock)
            }
        } label: {
            Image(systemName: "lock.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: Self.width, height: Size.stepIcon)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Locked: the chat asks before changing this text")
        .accessibilityLabel("Locked")
    }
}

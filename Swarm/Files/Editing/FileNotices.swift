import SwiftUI

extension EnvironmentValues {
    /// The chat whose files a pane shows, whose edits and locks the pane follows.
    @Entry var fileChat: Conversation? = nil
}

/// What happened to the open file on its host, over the text: a change that came in, with Undo,
/// one that was undone, with Redo, or one that clashes with yours, with the choice between them.
/// It goes with its cross, or by itself once it's been seen, except for a clash. One glass capsule:
/// buttons in the glass style each take the app's near-black tint on the Mac.
struct FileNotice: View {
    let doc: RemoteDocument
    /// The agent that made the change, when it was at work.
    let changedBy: String?
    /// The pointer is over it, so it stays.
    @Binding var held: Bool
    let show: () -> Void
    /// Why Undo or Redo couldn't.
    @State private var failed: String?

    #if os(macOS)
    /// Over the bottom, with the app's other floating bars: under the toolbar it reads as a
    /// second one, and pushes the text down as a change comes in.
    static let edge = VerticalEdge.bottom
    /// Lower than the format bar it floats over, as it comes and goes.
    static let height: CGFloat = 26
    /// Between the notice and the format bar under it.
    static let gap = Space.row
    #else
    /// While editing, clear of the keyboard and its bar.
    static let edge = VerticalEdge.top
    static let height: CGFloat = 36
    /// Between the notice and the bar over it.
    static let gap = Space.s
    #endif

    var body: some View {
        Group {
            if doc.conflict {
                Menu {
                    Button("Keep Mine") { Task { await doc.save(force: true) } }
                    Button("Use Theirs") { Task { await doc.takeTheirs() } }
                } label: {
                    label("You and \(changedBy ?? doc.host.name) changed the same lines", symbol: "exclamationmark.triangle", opens: "chevron.down")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .noticeGlass()
            } else {
                switch doc.news {
                case .changed(let change):
                    HStack(spacing: 0) {
                        Button(action: show) { label(failed ?? change.summary(by: changedBy, on: doc.host.name), symbol: "pencil.line") }
                            .help("Show the Change")
                        if change.canUndo { action("Undo") { await doc.undoHostChange() } }
                        close
                    }
                    .noticeGlass(Theme.Diff.addedLine)
                case .undone:
                    HStack(spacing: 0) {
                        label(failed ?? "Change undone", symbol: "arrow.uturn.backward")
                        action("Redo") { await doc.redoHostChange() }
                        close
                    }
                    .noticeGlass()
                case nil: EmptyView()
                }
            }
        }
        .onHover { held = $0 }
        .onDisappear { held = false }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .transition(.move(edge: Self.edge == .top ? .top : .bottom).combined(with: .opacity))
        .onChange(of: doc.news) { failed = nil }
    }

    /// Undo or Redo, which goes when what was typed since is in its way. Undo asks nothing first,
    /// since Redo takes it back.
    @ViewBuilder private func action(_ title: String, run: @escaping () async -> Bool) -> some View {
        if failed == nil {
            button { Task { if await !run() { failed = "You've edited these lines since" } } } label: {
                Text(title).padding(.horizontal, Space.m)
            }
        }
    }

    /// Puts the notice and the green in the text away, and keeps the change.
    private var close: some View {
        button { doc.markNewsSeen() } label: {
            Image(systemName: "xmark")
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .frame(width: Self.height)
        }
        .accessibilityLabel("Close")
        .help("Close")
    }

    /// Set off by a line, so two in a row don't read as one.
    private func button(run: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        HStack(spacing: 0) {
            Divider().frame(height: Space.m)
            Button {
                Haptics.tap()
                run()
            } label: {
                label()
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    /// The capsule's words, tall enough to press anywhere along it.
    private func label(_ text: String, symbol: String, opens: String? = nil) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol).imageScale(.small).foregroundStyle(.secondary)
            Text(text)
            if let opens { Image(systemName: opens).imageScale(.small).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, Space.sm)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
    }
}

private extension View {
    /// The notice's glass, with a change in the green its lines have in the text. The color is a
    /// fill, since the Mac drops a glass tint in a window that isn't in front.
    func noticeGlass(_ color: Color = .clear) -> some View {
        frame(height: FileNotice.height)
            .foregroundStyle(.primary)
            .background(color.opacity(0.8), in: .capsule)
            .glassEffect(.regular.interactive(), in: .capsule)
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
        .fileSheet(maxWidth: 1200)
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

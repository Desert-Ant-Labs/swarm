import SwiftUI

extension EnvironmentValues {
    /// The chat whose files a pane shows, whose edits and locks the pane follows.
    @Entry var fileChat: Conversation? = nil
}

/// What happened to the open file on its host, over the text: a change that came in, with Undo,
/// or one that clashes with yours, with the choice between them. One glass capsule: buttons in
/// the glass style each take the app's near-black tint on the Mac.
struct FileNotice: View {
    let doc: RemoteDocument
    /// The agent that made the change, when it was at work.
    let changedBy: String?
    let show: () -> Void
    @State private var undoFailed = false

    #if os(macOS)
    /// Over the bottom, with the app's other floating bars: under the toolbar it reads as a
    /// second one, and pushes the text down as a change comes in.
    static let edge = VerticalEdge.bottom
    /// Lower than the format bar it floats over, as it comes and goes.
    static let height: CGFloat = 26
    /// Between the notice and the format bar under it.
    static let gap = Space.row
    #else
    /// Clear of the keyboard and its bar.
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
                        .padding(.trailing, Space.sm)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .noticeGlass()
            } else if let change = doc.hostChange {
                HStack(spacing: 0) {
                    Button(action: show) {
                        label(undoFailed ? "You've edited these lines since" : change.summary(by: changedBy, on: doc.host.name),
                              symbol: "pencil.line")
                            .padding(.trailing, Space.s)
                    }
                    .help("Show the Change")
                    Divider().frame(height: Space.m)
                    if !undoFailed {
                        Button {
                            Haptics.tap()
                            Task { undoFailed = await !doc.undoHostChange() }
                        } label: {
                            Text("Undo")
                                .padding(.leading, Space.s)
                                .frame(maxHeight: .infinity)
                                .contentShape(.rect)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    Button { doc.keepHostChange() } label: {
                        Image(systemName: "xmark")
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            .frame(width: Self.height, height: Self.height)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Keep the Change")
                    .help("Keep the Change")
                }
                .noticeGlass(Theme.Diff.addedLine)
            }
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .transition(.move(edge: Self.edge == .top ? .top : .bottom).combined(with: .opacity))
        .onChange(of: doc.hostChange) { undoFailed = false }
    }

    /// The capsule's words, tall enough to press anywhere along it.
    private func label(_ text: String, symbol: String, opens: String? = nil) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol).imageScale(.small).foregroundStyle(.secondary)
            Text(text)
            if let opens { Image(systemName: opens).imageScale(.small).foregroundStyle(.secondary) }
        }
        .padding(.leading, Space.sm)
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

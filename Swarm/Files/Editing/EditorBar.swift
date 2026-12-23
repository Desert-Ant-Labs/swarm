import SwiftUI

/// The Markdown formats as menu items: the Format menu's on the Mac and iPad, and the toolbar's.
struct FormatMenuItems: View {
    let editor: EditorController

    static let sections: [[MarkdownCommand]] = [
        [.heading(0), .heading(1), .heading(2), .heading(3)],
        [.bold, .italic, .strike, .code, .link],
        [.tasks, .bullets, .numbers, .quote],
        [.codeBlock, .divider],
        [.check, .indent, .outdent, .moveUp, .moveDown],
    ]

    var body: some View {
        ForEach(Self.sections, id: \.self) { commands in
            Section {
                ForEach(commands, id: \.self) { FormatToggle(editor: editor, command: $0) }
            }
        }
    }
}

/// One format, on while the selection has it.
struct FormatToggle: View {
    let editor: EditorController
    let command: MarkdownCommand

    var body: some View {
        Toggle(command.title, systemImage: command.symbol,
               isOn: Binding(get: { editor.active.contains(command) }, set: { _ in editor.perform(command) }))
    }
}

/// The formats on the Mac and iPad, over the bottom of the text, which leaves the toolbar to the
/// file. The Format menu at the start has them all; the Mac folds the less used ones into it
/// when the panel is narrow.
struct FormatBar: View {
    let editor: EditorController

    #if os(macOS)
    static let isUsed = true
    private static let height: CGFloat = 36
    private static let button = CGSize(width: 32, height: 28)
    private static let margin = Space.l
    #else
    /// An iPhone has them on its keyboard instead, see `EditorKeyboardBar`.
    static var isUsed: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private static let height: CGFloat = 48
    private static let button = CGSize(width: 44, height: 40)
    private static let margin = Space.m
    #endif
    /// The room the text keeps at its end, to scroll clear of the bar.
    static var room: CGFloat { height + margin * 2 }

    var body: some View {
        GlassEffectContainer(spacing: Space.s) {
            #if os(macOS)
            ViewThatFits(in: .horizontal) {
                groups([.bold, .italic, .strike, .link, .code], [.tasks, .bullets, .numbers, .quote])
                groups([.bold, .italic, .link], [.tasks, .bullets])
                groups([.bold, .italic], [])
            }
            #else
            // As on an iPhone's keyboard: the everyday formats and Undo, and only while writing.
            if editor.focused {
                HStack(spacing: Space.s) {
                    groups([.bold, .italic, .link, .tasks, .bullets], [])
                    group {
                        Button("Undo", systemImage: "arrow.uturn.backward") { editor.undo() }
                            .frame(width: Self.button.width, height: Self.button.height)
                            .disabled(!editor.canUndo)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
            }
            #endif
        }
        .animation(Motion.quick, value: editor.focused)
        .labelStyle(.iconOnly)
        .toggleStyle(.button)
        .buttonStyle(.borderless)
        .controlSize(.large)
        .tint(.primary)
        .padding(Self.margin)
    }

    private func groups(_ words: [MarkdownCommand], _ lines: [MarkdownCommand]) -> some View {
        HStack(spacing: Space.s) {
            group {
                Menu("Format", systemImage: "textformat") { FormatMenuItems(editor: editor) }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .frame(width: Self.button.width, height: Self.button.height)
                    .help("Format")
                toggles(words)
            }
            if !lines.isEmpty { group { toggles(lines) } }
        }
        .fixedSize()
    }

    private func toggles(_ commands: [MarkdownCommand]) -> some View {
        ForEach(commands, id: \.self) { command in
            FormatToggle(editor: editor, command: command)
                .foregroundStyle(.primary)
                .frame(width: Self.button.width, height: Self.button.height)
                .background(editor.active.contains(command) ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(.clear), in: .capsule)
                .help(command.title)
        }
    }

    private func group(@ViewBuilder _ items: () -> some View) -> some View {
        HStack(spacing: Space.xs, content: items)
            .padding(.horizontal, Space.s)
            .frame(height: Self.height)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// The Format menu, for the Markdown editor of the window in front.
struct FormatCommands: Commands {
    @FocusedValue(EditorController.self) private var editor

    var body: some Commands {
        CommandMenu("Format") {
            if let editor {
                FormatMenuItems(editor: editor)
            } else {
                Button("Open a Markdown File to Format") {}.disabled(true)
            }
        }
    }
}

/// The marks behind and beside the editor's text: a tint under locked lines and under the lines a
/// chat changed. The text view's own ground is clear, so the tints show through under the words.
struct EditorTints: View {
    let editor: EditorController
    let marks: [EditorMark]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(marks) { mark in
                if let frame = editor.frames[mark.id] {
                    RoundedRectangle.rounded(Radius.s)
                        .fill(mark.kind == .change ? Theme.Diff.addedLine : Theme.fill.opacity(0.55))
                        .frame(width: frame.width + Space.s * 2, height: frame.height + Space.xs * 2)
                        .offset(x: frame.minX - Space.s, y: frame.minY - Space.xs)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The lock beside each locked run of lines, with its menu.
struct EditorLockMarks: View {
    let editor: EditorController
    let marks: [EditorMark]
    let unlock: (LineLock) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(marks) { mark in
                if case .lock(let lock) = mark.kind, let frame = editor.frames[mark.id] {
                    LockMark(lock: lock) { unlock(lock) }
                        .offset(x: frame.minX - Space.s - LockMark.width, y: frame.minY + 3)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

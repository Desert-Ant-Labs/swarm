import SwiftUI

/// Keyboard navigation in the menu bar on Mac and iPad: next and previous session, and Command-1 to 9 for the first nine.
struct SwarmCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Find in Conversation…") { model.findInConversation += 1 }
                .keyboardShortcut("f", modifiers: .command)
        }
        CommandMenu("Session") {
            Button("Command Panel…") { model.showCommands = true }
                .keyboardShortcut("k", modifiers: .command)
            Button("Switch Terminal and Chat") {
                if let id = model.selectedID { model.toggleMode(for: id) }
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(model.selectedID.flatMap(model.session(id:))?.hasConversation != true)
            Button("End Session…") { closeCommand() }
                .keyboardShortcut(split ? nil : KeyboardShortcut("w", modifiers: .command))
            Divider()
            Button("Split Right") { withAnimation(Motion.gentle) { model.split(.sideBySide) } }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(!model.canSplit)
            Button("Split Down") { withAnimation(Motion.gentle) { model.split(.stacked) } }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!model.canSplit)
            Button("Close Pane") { closePaneCommand() }
                .keyboardShortcut(split ? KeyboardShortcut("w", modifiers: .command) : nil)
                .disabled(!split)
            Button("Next Pane") { model.layout.focus(offset: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!split)
            Button("Previous Pane") { model.layout.focus(offset: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!split)
            Divider()
            Button("Next Session") { model.selectSession(offset: 1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous Session") { model.selectSession(offset: -1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Divider()
            let list = Array(model.visibleSessions.prefix(9))
            ForEach(Array(list.enumerated()), id: \.element.id) { n, s in
                Button(s.name) { model.selectSession(at: n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n + 1)")), modifiers: .command)
            }
        }
        #if os(macOS)
        // ⌘W belongs to End Session in the main window; Close stays in the File menu without it.
        CommandGroup(replacing: .saveItem) {
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
        }
        #endif
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.showShortcuts = true }
                .keyboardShortcut("/", modifiers: .command)
        }
    }

    /// More than one pane shows, so ⌘W closes the focused pane instead of ending its session.
    private var split: Bool { model.layout.isSplit && model.panesFit }

    /// Ends the selected session, after asking, in the main window; closes any other window.
    /// A shell outside tmux closes at once, like a Terminal tab.
    private func closeCommand() {
        if closedOtherWindow() { return }
        guard let id = model.selectedID else { return }
        if model.shell(id: id) != nil { model.closeShell(id); return }
        guard let s = model.session(id: id) else { return }
        model.confirmEnd = s
    }

    /// Closes the focused pane in the main window; closes any other window.
    private func closePaneCommand() {
        if closedOtherWindow() { return }
        withAnimation(Motion.gentle) { model.closePane() }
    }

    /// ⌘W in a window other than the main one, such as a file's, closes that window.
    private func closedOtherWindow() -> Bool {
        #if os(macOS)
        if let window = NSApp.keyWindow, !window.frameAutosaveName.contains("RootView") {
            window.performClose(nil)
            return true
        }
        #endif
        return false
    }
}

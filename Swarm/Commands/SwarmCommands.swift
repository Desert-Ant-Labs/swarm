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
                .keyboardShortcut("w", modifiers: .command)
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

    /// Ends the selected session, after asking, in the main window; closes any other window.
    /// A shell outside tmux closes at once, like a Terminal tab.
    private func closeCommand() {
        #if os(macOS)
        if let window = NSApp.keyWindow, !window.frameAutosaveName.contains("RootView") {
            window.performClose(nil)
            return
        }
        #endif
        guard let id = model.selectedID else { return }
        if model.shell(id: id) != nil { model.closeShell(id); return }
        guard let s = model.session(id: id) else { return }
        model.confirmEnd = s
    }
}

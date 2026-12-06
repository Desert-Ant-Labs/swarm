import SwiftUI

/// A session row's context menu. Built from the row's marks, not the store's: the menu is made
/// with the row, and reading the store here would redraw the list on every scan.
struct SessionRowMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    let row: Sidebar.Row
    let groupNames: [String]
    let dialogs: SessionListDialogs

    var body: some View {
        let s = row.session
        OpenInNewWindowButton(id: s.id)
        Button("Rename…", systemImage: "pencil") { dialogs.rename(s) }
        Button("Tag…", systemImage: row.icon ?? "tag") { dialogs.choosingIcon = s }
        Menu("Group", systemImage: "folder") {
            let current = row.group
            ForEach(groupNames, id: \.self) { name in
                Button(name, systemImage: name == current ? "checkmark" : "folder") {
                    withAnimation(Motion.gentle) { model.sessions.setGroup(name, for: s.id) }
                }
                .disabled(name == current)
            }
            if !groupNames.isEmpty { Divider() }
            Button("New Group…", systemImage: "folder.badge.plus") { dialogs.newGroup(with: s) }
            if current != nil {
                Button("Remove from Group", systemImage: "folder.badge.minus") {
                    withAnimation(Motion.gentle) { model.sessions.setGroup(nil, for: s.id) }
                }
            }
        }
        SessionNotifyMenu(id: s.id)
        if row.hidden {
            Button("Unhide", systemImage: "eye") { withAnimation(Motion.gentle) { model.sessions.setHidden(false, for: s.id) } }
        } else {
            Button("Hide", systemImage: "eye.slash") { withAnimation(Motion.gentle) { model.sessions.setHidden(true, for: s.id) } }
        }
        #if os(macOS)
        if let editor = CodeEditor.chosen, let host = model.hosts.host(named: s.host) {
            Button("Open in \(editor.title)", systemImage: "chevron.left.forwardslash.chevron.right") {
                editor.open(s.path, on: host, home: Self.home(of: s.path))
            }
        }
        #endif
        Button("Copy Attach", systemImage: "doc.on.doc") {
            Pasteboard.string = "ssh -t \(s.host) " + shellQuoted("tmux \(s.tmuxFlags)attach -t \(shellQuoted("=" + s.name))")
        }
        if model.terminals.existing(s.id) != nil {
            Button("Close", systemImage: "rectangle.portrait.and.arrow.right") {
                model.terminals.close(s.id)
                if window.selectedID == s.id { window.selectedID = nil }
            }
        }
        Divider()
        Button("End Session", systemImage: "xmark", role: .destructive) { dialogs.end(s, in: model) }
            .tint(Theme.destructive)
    }

    /// The home folder that contains a path (/Users/you or /home/you), for finding the path on a mounted share.
    static func home(of path: String) -> String {
        let parts = path.split(separator: "/")
        if parts.count >= 2, ["Users", "home"].contains(parts[0]) { return "/\(parts[0])/\(parts[1])" }
        return "/"
    }
}

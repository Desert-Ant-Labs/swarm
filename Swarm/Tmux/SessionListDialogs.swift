import SwiftUI

/// What the session list asks about: renaming a session or a group, a new group, a tag, and
/// ending a session someone is attached to. Kept apart from the list so a row's menu opens one
/// without the list reading any of it.
@MainActor
@Observable
final class SessionListDialogs {
    var renaming: TmuxSession?
    var newName = ""
    var choosingIcon: TmuxSession?
    var choosingShellIcon: AppShell?
    var confirmKill: TmuxSession?
    /// The session a new group starts with, and the group being renamed.
    var groupingSession: TmuxSession?
    var renamingGroup: String?
    var newGroupName = ""

    func rename(_ s: TmuxSession) {
        newName = s.name
        renaming = s
    }

    func newGroup(with s: TmuxSession) {
        newGroupName = ""
        groupingSession = s
    }

    func renameGroup(_ name: String) {
        newGroupName = name
        renamingGroup = name
    }

    /// Asks first when someone else is attached; otherwise ends the session at once.
    func end(_ s: TmuxSession, in model: AppModel) {
        if s.attached && model.terminals.existing(s.id) == nil {
            confirmKill = s
        } else {
            model.endSession(s)
        }
    }
}

extension View {
    /// The session list's sheet, alerts and confirmation, shown from `dialogs`.
    func sessionListDialogs(_ dialogs: SessionListDialogs) -> some View {
        modifier(SessionListDialogsModifier(dialogs: dialogs))
    }
}

private struct SessionListDialogsModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Bindable var dialogs: SessionListDialogs

    func body(content: Content) -> some View {
        content
            .sheet(item: $dialogs.choosingIcon) { s in
                SessionIconPicker(name: s.name, current: model.sessions.icons[s.id], tag: model.sessions.tags[s.id],
                                  onTag: { tag in withAnimation(Motion.gentle) { model.sessions.setTag(tag, for: s.id) } }) { icon in
                    withAnimation(Motion.gentle) { model.sessions.setIcon(icon, for: s.id) }
                }
                .leadingSheet()
            }
            .sheet(item: $dialogs.choosingShellIcon) { s in
                SessionIconPicker(name: s.name, current: model.shell(id: s.id)?.icon, tag: model.shell(id: s.id)?.tag,
                                  onTag: { tag in withAnimation(Motion.gentle) { model.updateShell(s.id) { $0.tag = tag } } }) { icon in
                    withAnimation(Motion.gentle) { model.updateShell(s.id) { $0.icon = icon } }
                }
                .leadingSheet()
            }
            .alert("Rename Session", isPresented: Binding(presenting: $dialogs.renaming)) {
                TextField("Name", text: $dialogs.newName)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                Button("Rename") {
                    if let s = dialogs.renaming { model.rename(s, to: dialogs.newName) }
                    dialogs.renaming = nil
                }
                Button("Cancel", role: .cancel) { dialogs.renaming = nil }
            }
            .alert("New Group", isPresented: Binding(presenting: $dialogs.groupingSession)) {
                TextField("Name", text: $dialogs.newGroupName)
                Button("Create") {
                    let name = dialogs.newGroupName
                    if let s = dialogs.groupingSession, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                        withAnimation(Motion.gentle) { model.sessions.setGroup(name, for: s.id) }
                    }
                    dialogs.groupingSession = nil
                }
                Button("Cancel", role: .cancel) { dialogs.groupingSession = nil }
            }
            .alert("Rename Group", isPresented: Binding(presenting: $dialogs.renamingGroup)) {
                TextField("Name", text: $dialogs.newGroupName)
                Button("Rename") {
                    if let old = dialogs.renamingGroup { model.sessions.renameGroup(old, to: dialogs.newGroupName) }
                    dialogs.renamingGroup = nil
                }
                Button("Cancel", role: .cancel) { dialogs.renamingGroup = nil }
            }
            .confirmationDialog(dialogs.confirmKill.map { "End \($0.name) on \($0.host)?" } ?? "",
                                isPresented: Binding(presenting: $dialogs.confirmKill),
                                titleVisibility: .visible) {
                Button("End Session", role: .destructive) {
                    if let s = dialogs.confirmKill { model.endSession(s) }
                    dialogs.confirmKill = nil
                }
            } message: {
                Text("Someone is attached to it right now.")
            }
    }
}

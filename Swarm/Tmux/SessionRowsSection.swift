import SwiftUI

/// The session rows and group headers, in the user's order, draggable to reorder and regroup.
/// Where the app keeps the selection itself, rows can't be selected by the list, since a click
/// would paint the table's highlight behind the card with nothing to clear it.
struct SessionRowsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.defaultMinListRowHeight) private var minRowHeight
    /// The group whose header a dragged session is over.
    @State private var dropTarget: String?
    let sidebar: Sidebar
    let dialogs: SessionListDialogs
    /// Whether the list's own selection opens a session.
    let selects: Bool
    let compact: Bool

    var body: some View {
        Section {
            let items = sidebar.items
            ForEach(items) { item in
                switch item {
                case .session(let s, _):
                    if let row = sidebar.rows[s.id] {
                        sessionRow(row, shortcut: sidebar.shortcuts[s.id])
                    }
                case .group(let name, let members):
                    let collapsed = model.sessions.collapsedGroups.contains(name)
                    SessionGroupRow(name: name, members: members, collapsed: collapsed, minHeight: minRowHeight,
                                    dropTarget: $dropTarget)
                        .selectionDisabled()
                        .listRowBackground(GroupHeaderCard(name: name, targeted: dropTarget == name))
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: Space.xs, bottom: 0, trailing: Space.xs))
                        .contextMenu {
                            Button("Rename Group…", systemImage: "pencil") { dialogs.renameGroup(name) }
                            Button("Ungroup", systemImage: "folder.badge.minus") {
                                withAnimation(Motion.gentle) { model.sessions.ungroup(name) }
                            }
                        }
                }
            }
            .onMove { source, destination in
                guard let from = source.first else { return }
                withAnimation(Motion.gentle) { model.sessions.drop(items, from: from, to: destination) }
            }
        }
    }

    private func sessionRow(_ row: Sidebar.Row, shortcut: Int?) -> some View {
        let s = row.session
        let card = row.card
        let selected = window.selectedID == s.id
        return SessionRow(session: s, isOpen: model.terminals.existing(s.id) != nil,
                          isUnread: !selected && row.unread, isSelected: selected,
                          tag: row.tag, icon: row.icon, lastActive: row.lastActive, machineSymbol: row.machineSymbol,
                          shortcut: shortcut,
                          editTag: { dialogs.choosingIcon = s })
            .equatable()
            .padding(.bottom, card == .bottom ? Space.xs : 0)
            .fixedInk(colorScheme)
            .opacity(row.hidden ? 0.45 : row.stale ? 0.6 : 1)
            .animation(Motion.gentle, value: row.stale)
            .sidebarRow(id: s.id, selects: selects, compact: compact) {
                ZStack {
                    if let card { GroupCardSlice(piece: card) }
                    RowHighlight(selected: selected, flat: card != nil)
                        .padding(.horizontal, card == nil ? 0 : Space.s)
                        .padding(.bottom, card == .bottom ? Space.xs : 0)
                }
            }
            .itemProvider { SessionDrag.provider(s.id) }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { dialogs.end(s, in: model) } label: { Label("End", systemImage: "xmark") }
                    .tint(Theme.destructive)
                Button { dialogs.rename(s) } label: { Label("Rename", systemImage: "pencil") }
                    .tint(Theme.neutral)
            }
            .contextMenu { SessionRowMenu(row: row, groupNames: sidebar.groupNames, dialogs: dialogs) }
    }
}

/// Shells outside tmux, above the tmux sessions since only this app has them.
struct ShellRowsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.colorScheme) private var colorScheme
    let selects: Bool
    let compact: Bool

    var body: some View {
        if !model.shells.isEmpty {
            Section {
                ForEach(model.shells) { shell in
                    ShellRow(shell: shell)
                        .fixedInk(colorScheme)
                        .sidebarRow(id: shell.id, selects: selects, compact: compact) {
                            RowHighlight(selected: window.selectedID == shell.id, flat: false)
                        }
                        .itemProvider { SessionDrag.provider(shell.id) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { model.closeShell(shell.id) } label: { Label("Close", systemImage: "xmark") }
                                .tint(Theme.destructive)
                        }
                        .contextMenu {
                            OpenInNewWindowButton(id: shell.id)
                            Button("Close Shell", systemImage: "xmark", role: .destructive) { model.closeShell(shell.id) }
                                .tint(Theme.destructive)
                        }
                }
            }
        }
    }
}

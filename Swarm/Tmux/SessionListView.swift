import SwiftUI
import DesertAntUI

/// Every session on every host, in the user's order, with what each is doing.
/// Focus effects are off because iPadOS with a keyboard paints a ring and white text over the row's card.
struct SessionListView: View {
    @Environment(\.defaultMinListRowHeight) private var minRowHeight
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isRegularWidth) private var isRegularWidth
    @Environment(\.listFillsWindow) private var compact
    @State private var renaming: TmuxSession?
    @State private var choosingIcon: TmuxSession?
    @State private var newName = ""
    @State private var confirmKill: TmuxSession?
    /// The session a new group starts with, and the group being renamed.
    @State private var groupingSession: TmuxSession?
    @State private var renamingGroup: String?
    @State private var newGroupName = ""
    /// The group whose header a dragged session is over.
    @State private var dropGroup: String?

    var body: some View {
        @Bindable var model = model
        let all = model.sessions.sessions
        let hiddenCount = all.filter { model.sessions.hidden.contains($0.id) }.count
        let sessions = model.showHidden || hiddenCount == 0 ? all : all.filter { !model.sessions.hidden.contains($0.id) }
        let waiting = sessions.filter { $0.state == .needsYou && !model.sessions.hidden.contains($0.id) }
        ScrollViewReader { proxy in
            List(selection: listSelection) {
                keyPrompt
                pinnedButton
                shellRows
                sessionRows(sessions)
                hiddenToggle(hiddenCount)
            }
            .overlay(alignment: .bottom) { attentionPill(waiting, proxy: proxy) }
            .animation(Motion.quick, value: waiting.isEmpty)
        #if DEBUG && targetEnvironment(simulator)
            .task {
                guard let id = DebugFlag.listScroll.value else { return }
                for _ in 0..<40 where model.session(id: id) == nil { try? await Task.sleep(for: .milliseconds(250)) }
                proxy.scrollTo(id, anchor: .center)
            }
        #endif
        }
        .modifier(ListStyleForWidth(compact: compact))
        .contentMargins(.horizontal, 0, for: .scrollContent)
        .focusable(false)
        .focusEffectDisabled()
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar.ignoresSafeArea())
            #if os(iOS)
            .containerBackground(Theme.sidebar, for: .navigation)
            #endif
        .animation(Motion.quick, value: SessionRow.animationKey(of: sessions, model: model))
        .sensoryFeedback(.impact(weight: .light), trigger: Set(waiting.map(\.id))) { old, new in
            !new.subtracting(old).isEmpty
        }
        .marksSessionsRead()
        .floatingChrome()
        .overlay {
            if sessions.isEmpty && !model.refusedHosts.isEmpty {
                AccessOnboarding()
            } else if sessions.isEmpty && model.shells.isEmpty {
                if model.sessions.lastScan == nil {
                    EmptyState(title: "Looking for sessions", icon: { Loading(size: .large) }, actions: { EmptyView() })
                } else {
                    EmptyState("No sessions", symbol: "terminal") {
                        EmptyStateButton(title: "New Session", symbol: "plus") { model.showNewSession = true }
                    }
                }
            }
        }
        .refreshable { await model.sessions.refresh() }
        .navigationTitle("Sessions")
        .toolbar(removing: .title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .sheet(item: $choosingIcon) { s in
            SessionIconPicker(name: s.name, current: model.sessions.icons[s.id], tag: model.sessions.tags[s.id],
                              onTag: { tag in withAnimation(Motion.gentle) { model.sessions.setTag(tag, for: s.id) } }) { icon in
                withAnimation(Motion.gentle) { model.sessions.setIcon(icon, for: s.id) }
            }
            .leadingSheet()
        }
        .alert("Rename Session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            Button("Rename") {
                if let s = renaming { model.rename(s, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("New Group", isPresented: Binding(get: { groupingSession != nil }, set: { if !$0 { groupingSession = nil } })) {
            TextField("Name", text: $newGroupName)
            Button("Create") {
                if let s = groupingSession, !newGroupName.trimmingCharacters(in: .whitespaces).isEmpty {
                    withAnimation(Motion.gentle) { model.sessions.setGroup(newGroupName, for: s.id) }
                }
                groupingSession = nil
            }
            Button("Cancel", role: .cancel) { groupingSession = nil }
        }
        .alert("Rename Group", isPresented: Binding(get: { renamingGroup != nil }, set: { if !$0 { renamingGroup = nil } })) {
            TextField("Name", text: $newGroupName)
            Button("Rename") {
                if let old = renamingGroup { model.sessions.renameGroup(old, to: newGroupName) }
                renamingGroup = nil
            }
            Button("Cancel", role: .cancel) { renamingGroup = nil }
        }
        .confirmationDialog(confirmKill.map { "End \($0.name) on \($0.host)?" } ?? "",
                            isPresented: Binding(get: { confirmKill != nil }, set: { if !$0 { confirmKill = nil } }),
                            titleVisibility: .visible) {
            Button("End Session", role: .destructive) {
                if let s = confirmKill { model.endSession(s) }
                confirmKill = nil
            }
        } message: {
            Text("Someone is attached to it right now.")
        }
    }

    // MARK: - Parts

    /// One line while some hosts refuse this device's key; with no sessions at all, the onboarding fills the list instead.
    @ViewBuilder private var keyPrompt: some View {
        let refused = model.refusedHosts
        if !refused.isEmpty, !model.sessions.sessions.isEmpty {
            AccessNotice(hosts: refused)
                .plainListRow()
                .selectionDisabled()
        }
    }

    @ViewBuilder private func attentionPill(_ waiting: [TmuxSession], proxy: ScrollViewProxy) -> some View {
        if let first = waiting.first {
            AttentionPill(count: waiting.count) {
                withAnimation(Motion.gentle) { proxy.scrollTo(first.id, anchor: .top) }
            }
            .padding(.bottom, Space.m)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder private var pinnedButton: some View {
        if !model.pins.pins.isEmpty {
            Button { model.showPinned = true } label: {
                Label("Pinned", systemImage: "pin")
            }
            .foregroundStyle(.primary)
            .listRowBackground(Color.clear)
            .selectionDisabled()
        }
    }

    /// Shells outside tmux, above the tmux sessions since only this app has them.
    @ViewBuilder private var shellRows: some View {
        if !model.shells.isEmpty {
            Section {
                ForEach(model.shells) { shell in
                    ShellRow(shell: shell)
                        .fixedInk(colorScheme)
                        .sidebarRow(id: shell.id, selects: listSelects, compact: compact) {
                            RowHighlight(selected: model.selectedID == shell.id, flat: false)
                        }
                        .itemProvider { SessionDrag.provider(shell.id) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { model.closeShell(shell.id) } label: { Label("Close", systemImage: "xmark") }
                                .tint(Theme.destructive)
                        }
                        .contextMenu {
                            OpenInSplitButtons(id: shell.id)
                            Button("Close Shell", systemImage: "xmark", role: .destructive) { model.closeShell(shell.id) }
                                .tint(Theme.destructive)
                        }
                }
            }
        }
    }

    /// The session rows. Where the app keeps the selection itself, rows can't be selected by
    /// the list, since a click would paint the table's highlight behind the card with nothing to clear it.
    private func sessionRows(_ sessions: [TmuxSession]) -> some View {
        Section {
            let numbers = Dictionary(model.visibleSessions.prefix(9).enumerated().map { ($1.id, $0 + 1) },
                                     uniquingKeysWith: { a, _ in a })
            let items = model.sessions.sidebarItems(sessions)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                switch item {
                case .session(let s, let group):
                    let last = group != nil && (index + 1 == items.count || items[index + 1].session.map { model.sessions.groups[$0.id] != group } ?? true)
                    sessionRow(s, numbers: numbers, card: group == nil ? nil : (last ? .bottom : .middle))
                case .group(let name, let members):
                    let collapsed = model.sessions.collapsedGroups.contains(name)
                    SessionGroupHeader(name: name, members: members, collapsed: collapsed) {
                        withAnimation(Motion.gentle) { model.sessions.toggleGroup(name) }
                    }
                    .padding(.top, Space.xs)
                    .padding(.bottom, collapsed ? Space.xs : 0)
                    // The row's full height, so the card behind it meets the next row.
                    .frame(minHeight: minRowHeight)
                    // Behind the header, not as the row's background: the list redrew that only
                    // after the sessions had folded away, square at the bottom until then.
                    .background { GroupCardSlice(piece: collapsed ? .whole : .top, insetSides: false) }
                    .overlay {
                        if dropGroup == name {
                            RoundedRectangle.rounded(Radius.m + 2)
                                .strokeBorder(Theme.accent, lineWidth: 2)
                                .padding(.vertical, Space.xs)
                        }
                    }
                    .onDrop(of: [SessionDrag.type], isTargeted: Binding(
                        get: { dropGroup == name },
                        set: { over in
                            if over { dropGroup = name } else if dropGroup == name { dropGroup = nil }
                        })) { providers in
                        guard let provider = providers.first else { return false }
                        SessionDrag.load(provider) { id in
                            withAnimation(Motion.gentle) { model.sessions.addToGroup(id, group: name) }
                        }
                        return true
                    }
                    .selectionDisabled()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: Space.xs, bottom: 0, trailing: Space.xs))
                    .contextMenu {
                        Button("Rename Group…", systemImage: "pencil") { newGroupName = name; renamingGroup = name }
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

    private func sessionRow(_ s: TmuxSession, numbers: [String: Int], card: GroupCardSlice.Piece?) -> some View {
        let selected = model.selectedID == s.id
        return SessionRow(session: s, isOpen: model.terminals.existing(s.id) != nil,
                          isUnread: !selected && model.sessions.isUnread(s), isSelected: selected,
                          tag: model.sessions.tags[s.id], icon: model.sessions.icons[s.id],
                          shortcut: model.commandHeld ? numbers[s.id] : nil,
                          editTag: { choosingIcon = s })
            .padding(.bottom, card == .bottom ? Space.xs : 0)
            .fixedInk(colorScheme)
            .opacity(model.sessions.hidden.contains(s.id) ? 0.45
                     : model.sessions.isStale(s) ? 0.6 : 1)
            .animation(Motion.gentle, value: model.sessions.isStale(s))
            .sidebarRow(id: s.id, selects: listSelects, compact: compact) {
                ZStack {
                    if let card { GroupCardSlice(piece: card) }
                    RowHighlight(selected: selected, flat: card != nil)
                        .padding(.horizontal, card == nil ? 0 : Space.s)
                        .padding(.bottom, card == .bottom ? Space.xs : 0)
                }
            }
            .itemProvider { SessionDrag.provider(s.id) }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { requestKill(s) } label: { Label("End", systemImage: "xmark") }
                    .tint(Theme.destructive)
                Button { beginRename(s) } label: { Label("Rename", systemImage: "pencil") }
                    .tint(Theme.neutral)
            }
            .contextMenu { menu(for: s) }
    }

    @ViewBuilder private func hiddenToggle(_ hiddenCount: Int) -> some View {
        if hiddenCount > 0 {
            Button(model.showHidden ? "Hide Hidden Sessions" : "Show \(hiddenCount) Hidden") {
                withAnimation(Motion.gentle) { model.showHidden.toggle() }
            }
            .buttonStyle(.plain)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .plainListRow()
            .selectionDisabled()
            .padding(.vertical, Space.s)
        }
    }

    /// The mark and name as a plain label on iOS (on the Mac, the top of the sidebar holds the window controls), then the actions.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .navigation) {
            HStack(spacing: Space.s) {
                DA.Mark(.inverted)
                    .frame(width: 24)
                Text("Swarm")
                    .font(.headline)
                    .fixedSize()
            }
            .foregroundStyle(.primary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Swarm")
        }
        .sharedBackgroundVisibility(.hidden)
        #endif
        SessionActions()
    }

    @ViewBuilder private func menu(for s: TmuxSession) -> some View {
        OpenInSplitButtons(id: s.id)
        Button("Rename…", systemImage: "pencil") { beginRename(s) }
        Button("Tag…", systemImage: model.sessions.icons[s.id] ?? "tag") { choosingIcon = s }
        Menu("Group", systemImage: "folder") {
            let current = model.sessions.groups[s.id]
            ForEach(model.sessions.groupNames, id: \.self) { name in
                Button(name, systemImage: name == current ? "checkmark" : "folder") {
                    withAnimation(Motion.gentle) { model.sessions.setGroup(name, for: s.id) }
                }
                .disabled(name == current)
            }
            if !model.sessions.groupNames.isEmpty { Divider() }
            Button("New Group…", systemImage: "folder.badge.plus") { newGroupName = ""; groupingSession = s }
            if current != nil {
                Button("Remove from Group", systemImage: "folder.badge.minus") {
                    withAnimation(Motion.gentle) { model.sessions.setGroup(nil, for: s.id) }
                }
            }
        }
        SessionNotifyMenu(id: s.id)
        if model.sessions.hidden.contains(s.id) {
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
                if model.selectedID == s.id { model.selectedID = nil }
            }
        }
        Divider()
        Button("End Session", systemImage: "xmark", role: .destructive) { requestKill(s) }
            .tint(Theme.destructive)
    }

    /// The home folder that contains a path (/Users/you or /home/you), for finding the path on a mounted share.
    private static func home(of path: String) -> String {
        let parts = path.split(separator: "/")
        if parts.count >= 2, ["Users", "home"].contains(parts[0]) { return "/\(parts[0])/\(parts[1])" }
        return "/"
    }

    private func beginRename(_ s: TmuxSession) {
        newName = s.name
        renaming = s
    }

    /// Asks first when someone else is attached; otherwise ends the session at once.
    private func requestKill(_ s: TmuxSession) {
        if s.attached && model.terminals.existing(s.id) == nil {
            confirmKill = s
        } else {
            model.endSession(s)
        }
    }
}

/// Plain on a phone-width screen, the sidebar style where the list is a column.
private struct ListStyleForWidth: ViewModifier {
    var compact: Bool
    func body(content: Content) -> some View {
        if compact { content.listStyle(.plain) } else { content.listStyle(.sidebar) }
    }
}

extension SessionListView {
    /// Whether the list's own selection opens a session, as on a stacked iPhone layout.
    var listSelects: Bool {
        #if os(macOS)
        false
        #else
        !isRegularWidth
        #endif
    }

    /// The list's selection, constant nil where the row's card shows it, since the
    /// system's selection would paint white text and a focus ring over the card.
    var listSelection: Binding<String?> {
        #if os(macOS)
        .constant(nil)
        #else
        isRegularWidth ? .constant(nil) : Binding(get: { model.selectedID }, set: { model.selectedID = $0 })
        #endif
    }
}

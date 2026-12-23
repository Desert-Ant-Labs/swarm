import SwiftUI

/// A session's own settings, from tapping its title: its name, tag, group and notifications,
/// whether it's hidden, and ending it. The same choices as its row's menu in the sidebar.
struct SessionInfoSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: TmuxSession
    @State private var name: String
    @State private var choosingTag = false
    @State private var confirmEnd = false
    @Bindable private var notify = NotifySettings.shared

    init(session: TmuxSession) {
        self.session = session
        _name = State(initialValue: session.name)
    }

    var body: some View {
        let id = session.id
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit(done)
                } header: {
                    Text("Name")
                } footer: {
                    Text([session.host, session.branch, session.path].compactMap { $0 }.joined(separator: " · "))
                }
                Section {
                    Button { choosingTag = true } label: {
                        LabeledContent("Tag") {
                            Image(systemName: model.sessions.icons[id] ?? "circle.fill")
                                .foregroundStyle(model.sessions.tags[id]?.color ?? .secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    Picker("Group", selection: Binding(
                        get: { model.sessions.groups[id] },
                        set: { group in withAnimation(Motion.gentle) { model.sessions.setGroup(group, for: id) } })) {
                        Text("None").tag(String?.none)
                        ForEach(model.sessions.groupNames, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Picker("Notifications", selection: Binding(
                        get: { notify.rule(for: id) },
                        set: { notify.setRule($0, for: id) })) {
                        Text("Default").tag(NotifySettings.SessionRule?.none)
                        ForEach(NotifySettings.SessionRule.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    Toggle("Hidden", isOn: Binding(
                        get: { model.sessions.hidden.contains(id) },
                        set: { hide in withAnimation(Motion.gentle) { model.sessions.setHidden(hide, for: id) } }))
                }
                Section {
                    Button("Copy Attach Command", systemImage: "doc.on.doc") {
                        Pasteboard.string = "ssh -t \(session.host) "
                            + shellQuoted("tmux \(session.tmuxFlags)attach -t \(shellQuoted("=" + session.name))")
                    }
                }
                Section {
                    Button("End Session", systemImage: "xmark", role: .destructive) { confirmEnd = true }
                        .foregroundStyle(Theme.destructive)
                }
            }
            .formStyle(.grouped)
            .sheetForm()
            .navigationTitle("Session")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { ConfirmButton("Done", action: done) }
            }
            .sheet(isPresented: $choosingTag) {
                SessionIconPicker(name: session.name, current: model.sessions.icons[id], tag: model.sessions.tags[id],
                                  onTag: { tag in withAnimation(Motion.gentle) { model.sessions.setTag(tag, for: id) } }) { icon in
                    withAnimation(Motion.gentle) { model.sessions.setIcon(icon, for: id) }
                }
            }
            .confirmationDialog("End \(session.name)?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("End Session", role: .destructive) {
                    dismiss()
                    model.endSession(session)
                }
            } message: {
                Text("This closes the tmux session and everything running in it.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 440)
        #endif
    }

    /// Renames on the way out when the name changed.
    private func done() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty, clean != session.name { model.rename(session, to: clean) }
        dismiss()
    }
}

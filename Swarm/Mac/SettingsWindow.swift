import SwiftUI

/// The Mac's Settings window: one tab per section, each a grouped form.
struct SettingsWindow: View {
    var body: some View {
        TabView {
            Form { GeneralRows() }
                .formStyle(.grouped)
                .frame(width: Self.width, height: 230)
                .tabItem { Label("General", systemImage: "gearshape") }
            HostsPane()
                .frame(width: Self.width, height: 400)
                .tabItem { Label("Hosts", systemImage: "server.rack") }
            DevicesPane()
                .frame(width: Self.width, height: 320)
                .tabItem { Label("Devices", systemImage: "key") }
            Form {
                Section {
                    NotificationRows()
                } footer: {
                    Text(NotificationFooter.text)
                }
            }
                .formStyle(.grouped)
                .frame(width: Self.width, height: 230)
                .tabItem { Label("Notifications", systemImage: "bell") }
            Form { TerminalRows() }
                .formStyle(.grouped)
                .frame(width: Self.width, height: 170)
                .tabItem { Label("Terminal", systemImage: "apple.terminal") }
        }
    }

    static let width: CGFloat = 520
}

private struct DevicesPane: View {
    var body: some View {
        Form {
            Section {
                DeviceRows()
            } footer: {
                Text(SettingsFooter.devices)
            }
        }
        .formStyle(.grouped)
    }
}

/// The host list with add and remove on the left, the selected host's fields on the right.
private struct HostsPane: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?
    @State private var draft: HostDraft?
    @State private var adding = false
    @State private var confirmForget = false
    @State private var confirmReset = false

    private var original: Host? { selection.flatMap(model.hosts.host(named:)) }

    var body: some View {
        HStack(spacing: 0) {
            list
                .frame(width: 170)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .hostKeyConfirmations(forget: $confirmForget, reset: $confirmReset, model: model)
        .onChange(of: selection, initial: true) { _, name in
            if let h = name.flatMap(model.hosts.host(named:)) {
                adding = false
                draft = HostDraft(h)
            } else if !adding {
                draft = nil
            }
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(model.hosts.hosts) { h in
                LabeledContent {
                    if h.name == model.hosts.defaultHostName { Text("Default") }
                } label: {
                    Text(h.name)
                    Text(verbatim: h.address)
                }
                .tag(h.name)
            }
            .onMove { model.hosts.hosts.move(fromOffsets: $0, toOffset: $1) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: Space.xs) {
                    Button("Add Host", systemImage: "plus") {
                        adding = true
                        selection = nil
                        draft = HostDraft()
                    }
                    Button("Remove Host", systemImage: "minus") {
                        if let original { model.removeHost(original) }
                        selection = nil
                    }
                    .disabled(original == nil)
                    Spacer()
                    Menu("More", systemImage: "ellipsis") {
                        HostKeyActions(confirmForget: $confirmForget, confirmReset: $confirmReset)
                    }
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(SettingsFooter.hostKeys)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .menuStyle(.button)
                .padding(Space.s)
            }
            .background(.bar)
        }
    }

    @ViewBuilder private var detail: some View {
        if let draft {
            let binding = Binding { self.draft ?? draft } set: { self.draft = $0 }
            let valid = draft.isValid(among: model.hosts.hosts, replacing: original?.name)
            let changed = adding || original.map { HostDraft($0) != draft } == true
            Form {
                HostFields(draft: binding)
            }
            .formStyle(.grouped)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    if let original {
                        if original.name == model.hosts.defaultHostName {
                            Text("Default").foregroundStyle(.secondary)
                        } else {
                            Button("Make Default") { model.hosts.defaultHostName = original.name }
                        }
                    }
                    Spacer()
                    Button(adding ? "Cancel" : "Revert") {
                        if adding { adding = false; self.draft = nil } else { self.draft = original.map(HostDraft.init) }
                    }
                    .disabled(!changed)
                    Button(adding ? "Add" : "Save") { save(draft) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!changed || !valid)
                }
                .padding([.horizontal, .bottom], Space.l)
            }
        } else {
            EmptyState("No host", symbol: "server.rack")
        }
    }

    private func save(_ draft: HostDraft) {
        let host = draft.host
        model.saveHost(host, replacing: adding ? nil : original)
        adding = false
        selection = host.name
        self.draft = HostDraft(host)
    }
}

/// The Appearance picker in the View menu.
struct AppearanceCommands: Commands {
    @AppStorage(Appearance.key) private var appearance: Appearance = .system

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases) { Text($0.title).tag($0) }
            }
            Divider()
        }
    }
}

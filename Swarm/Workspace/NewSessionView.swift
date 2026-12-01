import SwiftUI

/// The new session sheet: a name, a machine, a folder, and optionally an agent to start.
struct NewSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var hostName = ""
    @State private var name = ""
    @State private var directory = ""
    @State private var agentKind = UserDefaults.standard.string(forKey: DefaultsKey.newSessionAgent) ?? ""
    @State private var installed: [String: [String]] = AgentInstalls.cached
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Machine")
                        Spacer(minLength: Space.m)
                        Menu {
                            Picker("Machine", selection: $hostName) {
                                ForEach(model.hosts.hosts) { h in
                                    Label(h.name, systemImage: symbol(h.name)).tag(h.name)
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            HStack(spacing: Space.s) {
                                Image(systemName: symbol(hostName))
                                    .font(.system(size: 15))
                                    .frame(width: 22)
                                Text(hostName).mono(16)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Text("Run")
                        Spacer(minLength: Space.m)
                        Menu {
                            Picker("Run", selection: $agentKind) {
                                Label("Terminal", systemImage: "terminal").tag("")
                                ForEach(agents, id: \.kind) { a in
                                    Label { Text(a.name) } icon: { a.mark.image(size: 15) }
                                        .tag(a.kind.rawValue)
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            HStack(spacing: Space.s) {
                                Group {
                                    if let a = agent { a.mark.view(size: 15) }
                                    else { Image(systemName: "terminal").font(.system(size: 15)) }
                                }
                                .frame(width: 22)
                                Text(agent?.name ?? "Terminal")
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    #if os(macOS)
                    LabeledContent("Name") { nameField.labelsHidden() }
                    LabeledContent("Directory") { directoryField.labelsHidden() }
                    #else
                    nameField
                    directoryField
                    #endif
                } header: {
                    Text("Session")
                } footer: {
                    if taken {
                        Text("\(clean) already runs on \(hostName). Starting it attaches to it, like tn"
                             + (agent == nil ? "." : ", without starting \(agent!.shortName)."))
                    } else if clean != name.trimmingCharacters(in: .whitespaces), !clean.isEmpty {
                        Text("Will be called \(clean). tmux doesn't allow : . or spaces in names.")
                    }
                }
            }
            .formStyle(.grouped)
            .sheetForm()
            .animation(Motion.quick, value: hostName)
            .navigationTitle("New Session")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(taken ? "Attach" : "Start", action: create)
                        .disabled(clean.isEmpty || model.hosts.host(named: hostName) == nil)
                }
            }
        }
        .onAppear {
            if let preset = model.newSessionPreset {
                model.newSessionPreset = nil
                hostName = preset.host
                directory = preset.folder
                nameFocused = true
                return
            }
            if hostName.isEmpty { hostName = model.hosts.defaultHost?.name ?? "" }
            directory = lastFolder(on: hostName)
            nameFocused = true
        }
        .task(id: hostName) { await findAgents(on: hostName) }
        .onChange(of: hostName) { old, new in
            if directory.isEmpty || directory == lastFolder(on: old) {
                directory = lastFolder(on: new)
            }
        }
    }

    private var nameField: some View {
        TextField("Name", text: $name, prompt: Text("Name"))
            .mono(16)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            .focused($nameFocused)
            .submitLabel(.go)
            .onSubmit(create)
    }

    private var directoryField: some View {
        HStack(spacing: Space.s) {
            TextField("Directory (optional)", text: $directory, prompt: Text("~"))
                .mono(16)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            if let host = model.hosts.host(named: hostName) {
                Menu {
                    let recent = Self.recentFolders(on: hostName)
                    if !recent.isEmpty {
                        Section("Recent") {
                            ForEach(recent, id: \.self) { f in Button(f) { directory = f } }
                        }
                    }
                    if !recent.contains(host.startFolder) {
                        Button(host.startFolder) { directory = host.startFolder }
                    }
                } label: {
                    Image(systemName: "folder")
                }
                .menuIndicator(.hidden)
                .buttonStyle(.borderless)
                .fixedSize()
                .help("Recent folders on \(hostName)")
                .accessibilityLabel("Recent Folders on \(hostName)")
            }
        }
    }

    private var clean: String { SessionStore.sanitize(name) }

    private var taken: Bool {
        model.sessions.sessions.contains { $0.host == hostName && $0.socket == nil && $0.name == clean }
    }

    private func symbol(_ host: String) -> String {
        model.sessions.machines[host]?.symbol ?? "macmini"
    }

    /// The agents installed on this machine, or every agent until the scan returns.
    private var agents: [any AgentPlugin] {
        guard let found = installed[hostName] else { return Agents.all }
        return Agents.all.filter { found.contains($0.kind.rawValue) }
    }

    private var agent: (any AgentPlugin)? {
        agents.first { $0.kind.rawValue == agentKind }
    }

    /// The folder last used on this machine, or its configured start folder.
    private func lastFolder(on host: String) -> String {
        UserDefaults.standard.string(forKey: DefaultsKey.newSessionFolder(host: host))
            ?? model.hosts.host(named: host)?.startFolder ?? ""
    }

    /// Folders used on this machine, latest first, at most ten.
    private static func recentFolders(on host: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: DefaultsKey.newSessionRecentFolders(host: host)) ?? []
    }

    private func findAgents(on hostName: String) async {
        guard let host = model.hosts.host(named: hostName),
              let kinds = await AgentInstalls.find(on: host) else { return }
        installed[hostName] = kinds
    }

    private func create() {
        guard !clean.isEmpty, let host = model.hosts.host(named: hostName) else { return }
        let d = UserDefaults.standard
        let folder = directory.trimmingCharacters(in: .whitespaces)
        let used = folder.isEmpty ? "~" : folder
        d.set(used, forKey: DefaultsKey.newSessionFolder(host: hostName))
        let recent = [used] + Self.recentFolders(on: hostName).filter { $0 != used }
        d.set(Array(recent.prefix(10)), forKey: DefaultsKey.newSessionRecentFolders(host: hostName))
        d.set(agent?.kind.rawValue ?? "", forKey: DefaultsKey.newSessionAgent)
        model.startSession(name: clean, directory: folder, agent: agent, host: host)
        dismiss()
    }
}

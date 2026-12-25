import SwiftUI

/// The new session sheet: a name, a machine, a folder, and optionally an agent to start,
/// or a shell outside tmux that lives only in the app.
struct NewSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.dismiss) private var dismiss
    @State private var hostName = ""
    @State private var name = ""
    @State private var directory = ""
    @State private var agentKind = UserDefaults.standard.string(forKey: DefaultsKey.newSessionAgent) ?? ""
    @State private var installed: [String: [String]] = AgentInstalls.cached
    /// The models the chosen agent can start on at the chosen machine; nil while they're read.
    @State private var models: AgentInstalls.ModelList?
    /// What the machine is doing to get ready for the agent, shown while it does.
    @State private var settingUp: String?
    @State private var modelID = ""
    /// Counts Try Again's taps: part of the Model row's task id, so a tap reads the models again.
    @State private var modelsReload = 0
    @State private var choosingModelLocation = false
    /// Room left on the machine for a model to download, such as "85GB free".
    @State private var room: String?
    /// Whether the folder exists on the machine; nil until the check answers.
    @State private var folderExists: Bool?
    /// The name filled in from the folder, replaced while it's still what's in the field.
    @State private var suggested = ""
    @FocusState private var directoryFocused: Bool
    /// The cursor at the folder's end, so focusing the field doesn't select the folder.
    @State private var directorySelection: TextSelection?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Machine")
                        Spacer(minLength: Space.m)
                        Menu {
                            Picker("Machine", selection: $hostName) {
                                ForEach(model.hosts.thisMacFirst) { h in
                                    Label(h.name, systemImage: symbol(h.name)).tag(h.name)
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            HStack(spacing: Space.s) {
                                Image(systemName: symbol(hostName))
                                    .font(.system(size: 15))
                                    .frame(width: Size.rowIcon)
                                Text(hostName).mono(16)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .foregroundStyle(Self.value)
                        }
                    }
                    HStack {
                        Text("Run")
                        Spacer(minLength: Space.m)
                        Menu {
                            Picker("Run", selection: $agentKind) {
                                Label("Terminal", systemImage: "terminal").tag("")
                                Label("Terminal without tmux", systemImage: "apple.terminal").tag(Self.shellKind)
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
                                    else { Image(systemName: isShell ? "apple.terminal" : "terminal").font(.system(size: 15)) }
                                }
                                .frame(width: Size.rowIcon)
                                Text(agent?.name ?? (isShell ? "Terminal without tmux" : "Terminal"))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .foregroundStyle(Self.value)
                        }
                    }
                    if agent?.launchModels != nil { modelRow }
                }

                Section {
                    #if os(macOS)
                    LabeledContent("Directory") { directoryField.labelsHidden() }
                    LabeledContent("Name") { nameField.labelsHidden() }
                    #else
                    directoryField
                    nameField
                    #endif
                } header: {
                    Text("Session")
                } footer: {
                    if isShell {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Ends when you close it or quit Swarm, and only this device shows it.")
                            if folderExists == false { Text("New folder. Start creates it.") }
                        }
                    } else if taken {
                        Text("\(clean) already runs on \(hostName). Starting it attaches to it, like tn"
                             + (agent == nil ? "." : ", without starting \(agent!.shortName)."))
                    } else {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            let trimmed = name.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty, typedClean != trimmed, !typedClean.isEmpty {
                                Text("Will be called \(typedClean). tmux doesn't allow : . or spaces in names.")
                            }
                            if agentNeedsInstall, let agent {
                                Text("\(agent.name) isn't installed on \(hostName) yet. Start installs it first.")
                            }
                            if let modelNote { Text(modelNote) }
                            if folderExists == false {
                                Text("New folder. Start creates it.")
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .sheetForm()
            .animation(Motion.quick, value: hostName)
            .navigationTitle("New Session")
            .navigationDestination(isPresented: $choosingModelLocation) {
                if let agent, let storage = agent.modelStorage, let host = model.hosts.host(named: hostName) {
                    ModelLocationView(storage: storage, agent: agent, host: host) { modelsReload += 1 }
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton(taken ? "Attach" : "Start", action: create)
                        .keyboardShortcut(.defaultAction)
                        .disabled((clean.isEmpty && !isShell) || needsModel || model.hosts.host(named: hostName) == nil)
                }
            }
        }
        .onAppear {
            if let preset = window.newSessionPreset {
                window.newSessionPreset = nil
                hostName = preset.host
                directory = preset.folder
            } else {
                if hostName.isEmpty { hostName = model.hosts.newSessionHost?.name ?? "" }
                directory = startFolder(on: hostName)
            }
            suggestName()
            directorySelection = TextSelection(insertionPoint: directory.endIndex)
            directoryFocused = true
        }
        .task(id: hostName) { await findAgents(on: hostName) }
        #if DEBUG
        .task {
            guard DebugFlag.demoModelLocation.isSet else { return }
            agentKind = DesertAntPlugin().kind.rawValue
            try? await Task.sleep(for: .seconds(2))
            if DebugFlag.demoModelLocation.value == "list" { modelID = "muse-glimmer-1.5" } else { choosingModelLocation = true }
        }
        #endif
        .task(id: [hostName, agentKind, String(modelsReload)]) { await findModels() }
        .task(id: [hostName, agentKind, String(modelsReload), String(hasModels)]) { await findRoom() }
        .task(id: [hostName, folder]) { await checkFolder() }
        .onChange(of: hostName) { old, new in
            if directory.isEmpty || directory == startFolder(on: old) {
                directory = startFolder(on: new)
            }
            suggestName()
        }
        .onChange(of: directory) { suggestName() }
    }

    @ViewBuilder
    private func modelSection(_ title: String, _ models: [AgentModel]) -> some View {
        if !models.isEmpty {
            // A toggle per model, not a picker: an inline picker is a menu section of its own,
            // and its untitled section took the place of this one's header. The size goes on a
            // second, smaller line, so a long name doesn't push it onto a line by itself.
            Section(title) {
                ForEach(models) { m in
                    Toggle(isOn: Binding(get: { modelID == m.id }, set: { if $0 { modelID = m.id } })) {
                        Text(m.name)
                        if let detail = m.blocked ?? m.detail { Text(detail) }
                    }
                    .disabled(m.blocked != nil)
                }
            }
        }
    }

    /// A row's value. The color itself: `.secondary` in a menu's label fades the tint instead,
    /// which is dim in dark mode.
    private static let value = Color.secondary

    private var modelRow: some View {
        HStack {
            Text("Model")
            Spacer(minLength: Space.m)
            switch models {
            case .ready(let list) where !list.isEmpty:
                Menu {
                    modelSection("Available", list.filter { $0.onMachine && $0.blocked == nil })
                    modelSection(room.map { "Download (\($0))" } ?? "Download", list.filter { !$0.onMachine && $0.blocked == nil })
                    modelSection("Can\u{2019}t Run on \(hostName)", list.filter { $0.blocked != nil })
                    if agent?.modelStorage != nil {
                        Section { Button("Model Location…") { choosingModelLocation = true } }
                    }
                } label: {
                    HStack(spacing: Space.s) {
                        // A download's size under its name, so the cost stays with the choice.
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(pickedModel?.name ?? "None")
                            if let detail = pickedModel?.detail, pickedModel?.onMachine == false {
                                // In the name's gray: a lighter one on top of it was barely readable.
                                Text([detail, room].compactMap(\.self).joined(separator: ", ")).font(.footnote)
                            }
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(Self.value)
                }
            case .ready:
                Text("None").foregroundStyle(.secondary)
            case .failed:
                HStack(spacing: Space.m) {
                    Text("Unavailable").foregroundStyle(.secondary)
                    Button("Try Again") { modelsReload += 1 }
                        .buttonStyle(.borderless)
                }
            case nil:
                HStack(spacing: Space.s) {
                    if let settingUp { Text("\(settingUp)…").foregroundStyle(.secondary) }
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    private var hasModels: Bool { if case .ready = models { true } else { false } }

    /// Asks once the models are listed: before that, the machine may still be setting the agent up.
    private func findRoom() async {
        room = nil
        guard hasModels, let storage = agent?.modelStorage, let host = model.hosts.host(named: hostName) else { return }
        let found = await ModelLocations.read(storage, on: host)?.room
        if !Task.isCancelled { room = found }
    }

    /// The model Start uses, for an agent that lists them.
    private var pickedModel: AgentModel? {
        guard agent?.launchModels != nil, case .ready(let list) = models else { return nil }
        return list.first { $0.id == modelID && $0.blocked == nil }
    }

    /// An agent that lists models starts only on one of them. Attaching starts nothing.
    private var needsModel: Bool { agent?.launchModels != nil && pickedModel == nil && !taken }

    /// Sets the machine up for the chosen agent when it needs it, then reads its models. The
    /// models read there last time show meanwhile, unless the machine has setting up to do:
    /// then the row says what it does, and nothing starts before it's done. A machine that
    /// doesn't answer shows as unavailable, since nothing could start there.
    private func findModels() async {
        guard let agent, agent.launchModels != nil, let host = model.hosts.host(named: hostName) else {
            models = nil
            return
        }
        settingUp = nil
        let remembered = UserDefaults.standard.string(forKey: DefaultsKey.newSessionModel(host: hostName, agent: agent.kind.rawValue))
        let saved = AgentInstalls.savedModels(agent: agent.kind.rawValue, host: hostName)
        models = saved.map { .ready($0) }
        modelID = Self.modelChoice(in: saved ?? [], keeping: nil, remembered: remembered)
        var setUp = false
        let found = await AgentInstalls.models(of: agent, on: host) { step in
            settingUp = step
            models = nil
            setUp = true
        }
        guard !Task.isCancelled else { return }
        settingUp = nil
        models = found
        // A choice made while the models were read again stays, if it's still there.
        if case .ready(let list) = found { modelID = Self.modelChoice(in: list, keeping: modelID, remembered: remembered) }
        if setUp { await findAgents(on: hostName) }
    }

    /// The model the row picks: the one already picked when it's still listed, else the one
    /// last started on this machine, else the first.
    nonisolated static func modelChoice(in models: [AgentModel], keeping current: String?, remembered: String?) -> String {
        let models = models.filter { $0.blocked == nil }
        if let current, models.contains(where: { $0.id == current }) { return current }
        return models.first { $0.id == remembered }?.id ?? models.first?.id ?? ""
    }

    private var nameField: some View {
        TextField("Name", text: $name, prompt: Text(namePlaceholder))
            .mono(16)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit(create)
    }

    private var namePlaceholder: String {
        if isShell { return "shell" }
        return defaultSessionName.isEmpty ? "Name" : defaultSessionName
    }

    /// Free session name based on the chosen machine when the Name field is left empty.
    private var defaultSessionName: String {
        let running = Set(model.sessions.sessions.filter { $0.host == hostName && $0.socket == nil }.map(\.name))
        return Self.defaultSessionName(for: hostName, running: running)
    }

    static func defaultSessionName(for hostName: String, running: Set<String>) -> String {
        let base = SessionStore.sanitize(hostName)
        guard !base.isEmpty else { return "" }
        var next = base
        var n = 2
        while running.contains(next) { next = "\(base)-\(n)"; n += 1 }
        return next
    }

    /// Names the session after its folder until you type a name yourself: app, or app-2
    /// when a session called app already runs on the machine.
    private func suggestName() {
        guard name == suggested else { return }
        let folder = directory.trimmingCharacters(in: .whitespaces)
        let last = (folder as NSString).lastPathComponent
        // The default folder itself, like ~/Developer/, is where you pick a project, not one.
        let isStart = (folder as NSString).standardizingPath == (startFolder(on: hostName) as NSString).standardizingPath
        let base = SessionStore.sanitize(last == "~" || last == "/" || isStart ? "" : last)
        var next = base
        if !base.isEmpty {
            let running = Set(model.sessions.sessions.filter { $0.host == hostName && $0.socket == nil }.map(\.name))
            var n = 2
            while running.contains(next) { next = "\(base)-\(n)"; n += 1 }
        }
        name = next
        suggested = next
    }

    private var directoryField: some View {
        HStack(spacing: Space.s) {
            TextField("Directory (optional)", text: $directory, selection: $directorySelection, prompt: Text("~"))
                .mono(16)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .focused($directoryFocused)
                .submitLabel(.go)
                .onSubmit(create)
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

    private var typedClean: String { SessionStore.sanitize(name) }

    /// The session name Start uses: what you typed, or the machine's default name when blank.
    private var clean: String { typedClean.isEmpty ? defaultSessionName : typedClean }

    private var folder: String { directory.trimmingCharacters(in: .whitespaces) }

    /// Checks the folder once typing pauses, so each keystroke isn't a round trip.
    private func checkFolder() async {
        folderExists = nil
        guard !folder.isEmpty, folder != "~", let host = model.hosts.host(named: hostName) else { return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        let exists = await RemoteFiles.folderExists(folder, on: host)
        guard !Task.isCancelled else { return }
        folderExists = exists
    }

    /// The Run choice for a shell outside tmux; not an agent kind.
    private static let shellKind = "shell"

    private var isShell: Bool { agentKind == Self.shellKind }

    private var taken: Bool {
        !isShell && model.sessions.sessions.contains { $0.host == hostName && $0.socket == nil && $0.name == clean }
    }

    private func symbol(_ host: String) -> String {
        model.sessions.machines[host]?.symbol ?? "macmini"
    }

    /// The Model row's news: a model to download, a machine with none, or why there are none.
    private var modelNote: String? {
        guard let agent, agent.launchModels != nil else { return nil }
        switch models {
        case .failed(let problem): return problem
        case .ready(let list) where list.allSatisfy { $0.blocked != nil }:
            // The smallest is last, and the first to fit once there's room.
            return "No \(agent.name) model runs on \(hostName)." + (list.last?.blocked.map { " The smallest: \($0.prefix(1).lowercased() + $0.dropFirst())." } ?? "")
        default:
            guard let pickedModel, pickedModel.detail == nil else { return nil }
            return "\(pickedModel.name) isn't on \(hostName) yet. Start downloads it first\(pickedModel.detail.map { ", \($0)" } ?? "")."
        }
    }

    /// Whether the chosen agent is missing on `hostName` and will be installed when starting. An
    /// agent that sets the machine up does that before Start, in the Model row.
    private var agentNeedsInstall: Bool {
        guard let agent, agent.installCommand != nil, agent.setup == nil, let found = installed[hostName] else { return false }
        return !found.contains(agent.kind.rawValue)
    }

    /// The agents installed on this machine plus any that can self-install, or every agent until
    /// the scan returns, sorted by name.
    private var agents: [any AgentPlugin] {
        Self.orderedAgents(installed: installed[hostName])
    }

    static func orderedAgents(installed found: [String]?) -> [any AgentPlugin] {
        let list = found.map { kinds in
            Agents.all.filter { kinds.contains($0.kind.rawValue) || $0.installCommand != nil }
        } ?? Agents.all
        return list.sorted {
            $0.listedFirst != $1.listedFirst ? $0.listedFirst
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var agent: (any AgentPlugin)? {
        agents.first { $0.kind.rawValue == agentKind }
    }

    /// The machine's Default Folder from Settings.
    private func startFolder(on host: String) -> String {
        model.hosts.host(named: host)?.startFolder ?? ""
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
        guard !clean.isEmpty || isShell, let host = model.hosts.host(named: hostName) else { return }
        let d = UserDefaults.standard
        let used = folder.isEmpty ? "~" : folder
        let recent = [used] + Self.recentFolders(on: hostName).filter { $0 != used }
        d.set(Array(recent.prefix(10)), forKey: DefaultsKey.newSessionRecentFolders(host: hostName))
        d.set(agent?.kind.rawValue ?? "", forKey: DefaultsKey.newSessionAgent)
        if let agent, let pickedModel {
            d.set(pickedModel.id, forKey: DefaultsKey.newSessionModel(host: hostName, agent: agent.kind.rawValue))
        }
        if isShell {
            model.startShell(name: name, directory: folder, createFolder: folderExists != true, host: host)
            dismiss()
            return
        }
        // Unless the check found the folder, mkdir -p it: harmless when it exists, and Start
        // may come before the check answers.
        let installIfMissing = agent.map { a in
            a.installCommand != nil && !(installed[hostName]?.contains(a.kind.rawValue) ?? false)
        } ?? false
        model.startSession(name: clean, directory: folder, agent: agent, model: pickedModel?.id,
                           createFolder: folderExists != true, installIfMissing: installIfMissing, host: host)
        dismiss()
    }
}

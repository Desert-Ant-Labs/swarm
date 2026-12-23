import SwiftUI

/// Chooses where an agent keeps its models on a machine: the main drive, another drive, or a
/// folder. Opened from the model lists.
struct ModelLocationView: View {
    let storage: ModelStorage
    let agent: any AgentPlugin
    let host: Host
    /// Once the machine keeps them somewhere else, so its models are read again.
    var onChange: () -> Void

    /// A place to keep models: a folder, or nil for the standard one.
    private struct Choice: Equatable, Sendable { let folder: String? }

    @State private var location: ModelLocation?
    @State private var loading = true
    @State private var typing = false
    @State private var typed = ""
    /// Asked about first, since the models downloaded so far stay behind.
    @State private var asking: Choice?
    @State private var changing: Choice?
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            if let location {
                Section {
                    row(.init(folder: nil), free: location.mainFree)
                    ForEach(location.drives) { row(.init(folder: $0.path), free: $0.free) }
                    if let folder = location.folder, !location.drives.contains(where: { $0.path == folder }) {
                        row(.init(folder: folder), free: location.free)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        if location.isFixed {
                            Text("DAL_CACHE_DIR sets the location on \(host.name). Remove it there to choose one here.")
                        } else {
                            Text("\(agent.name) downloads models here on \(host.name).")
                        }
                        if let problem { Text(problem).foregroundStyle(Theme.attention) }
                    }
                }
                if !location.isFixed { folderSection }
            } else if loading {
                Section {
                    HStack(spacing: Space.m) {
                        ProgressView().controlSize(.small)
                        Text("Asking \(host.name) for its drives…").foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    Text("Couldn't read the model location on \(host.name).").foregroundStyle(.secondary)
                    Button("Try Again") { Task { await load() } }
                }
            }
        }
        .formStyle(.grouped)
        .sheetForm()
        .navigationTitle("Model Location")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .alert("Keep models on \(location?.name(of: asking?.folder) ?? "")?", isPresented: Binding(presenting: $asking), presenting: asking) { choice in
            Button("Change Location") { use(choice) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The \(ModelLocation.size(location?.used ?? 0)) already downloaded stays on \(location?.name(of: location?.folder) ?? ""), and \(agent.name) won't list it from the new location. Change back to use it again.")
        }
    }

    private func row(_ choice: Choice, free: Int64?) -> some View {
        let current = location?.folder == choice.folder
        return Button { pick(choice) } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(location?.name(of: choice.folder) ?? "")
                    if let free {
                        Text("\(ModelLocation.size(free)) free")
                            .font(.footnote).monospacedDigit()
                            .foregroundStyle(Color.primary.opacity(0.65))
                    }
                }
                Spacer(minLength: Space.m)
                if changing == choice {
                    ProgressView().controlSize(.small)
                } else if current {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(changing != nil || location?.isFixed == true)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var folderSection: some View {
        Section {
            if typing {
                HStack(spacing: Space.m) {
                    TextField("Folder", text: $typed, prompt: Text("/path/to/folder"))
                        .labelsHidden()
                        .mono(15)
                        .focused($focused)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .onSubmit(pickTyped)
                    Button("Use", action: pickTyped)
                        .disabled(ModelLocation.typed(typed) == nil || changing != nil)
                }
            } else {
                Button("Other Folder…") { typing = true; focused = true }
            }
        }
    }

    private func pickTyped() {
        if let folder = ModelLocation.typed(typed) { pick(.init(folder: folder)) }
    }

    private func pick(_ choice: Choice) {
        guard let location, changing == nil, choice.folder != location.folder else { return }
        if location.used > 0 { asking = choice } else { use(choice) }
    }

    private func load() async {
        loading = true
        location = await ModelLocations.read(storage, on: host)
        loading = false
    }

    private func use(_ choice: Choice) {
        changing = choice
        problem = nil
        Task {
            problem = await ModelLocations.use(choice.folder, storage, agent: agent, on: host)
            if problem == nil {
                await load()
                typing = false
                typed = ""
                onChange()
            }
            changing = nil
        }
    }
}

@MainActor
enum ModelLocations {
    static func read(_ storage: ModelStorage, on host: Host) async -> ModelLocation? {
        #if DEBUG
        if DemoMode.isOn { return DemoMode.modelLocation }
        #endif
        return (try? await ConnectionPool.shared.run(storage.read, on: host)) ?? nil
    }

    /// Why it couldn't, or nil. The model list saved for the machine goes, since it's about the
    /// old place.
    static func use(_ folder: String?, _ storage: ModelStorage, agent: any AgentPlugin, on host: Host) async -> String? {
        #if DEBUG
        if DemoMode.isOn { DemoMode.modelLocation.folder = folder; return nil }
        #endif
        do {
            if let problem = try await ConnectionPool.shared.run(storage.use(folder), on: host) { return problem }
        } catch { return "\(host.name) didn't answer." }
        UserDefaults.standard.removeObject(forKey: DefaultsKey.newSessionModels(host: host.name, agent: agent.kind.rawValue))
        return nil
    }
}

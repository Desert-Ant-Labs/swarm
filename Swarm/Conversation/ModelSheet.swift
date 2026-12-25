import SwiftUI

/// The models a session's machine fits, for an agent that downloads its own (Desert Ant): those
/// on the machine to switch to, the rest to download, each with its size and how far its download
/// is, and the edition. A download runs on the machine, so it goes on with the sheet closed and
/// shows on every device.
struct ModelSheet: View {
    let conversation: Conversation
    @Environment(\.dismiss) private var dismiss
    @State private var downloads: [String: ModelDownload] = [:]
    /// Downloads asked for that the machine hasn't reported yet.
    @State private var starting: Set<String> = []
    @State private var failedToStart: Set<String> = []
    /// Asked about before its files go.
    @State private var askingToDelete: AgentModel?
    @State private var deleting: Set<String> = []
    /// Why a model is still here after deleting it, by model id.
    @State private var notDeleted: [String: String] = [:]
    @State private var location: ModelLocation?
    @State private var choosingLocation = false

    private var host: String { conversation.host.name }
    private var models: [AgentModel] { conversation.catalogModels ?? [] }

    var body: some View {
        NavigationStack {
            Form {
                if conversation.catalogModels == nil {
                    Section {
                        HStack(spacing: Space.m) {
                            ProgressView().controlSize(.small)
                            Text("Asking \(host) for its models…").foregroundStyle(.secondary)
                        }
                    }
                } else if models.isEmpty {
                    Section { Text("No model fits \(host).").foregroundStyle(.secondary) }
                } else {
                    let here = models.filter { $0.onMachine && $0.blocked == nil }
                    let more = models.filter { !$0.onMachine && $0.blocked == nil }
                    let blocked = models.filter { $0.blocked != nil }
                    if !here.isEmpty {
                        Section("On \(host)") { ForEach(here) { installed($0) } }
                    }
                    if !more.isEmpty {
                        Section {
                            ForEach(more) { downloadable($0) }
                        } header: {
                            HStack {
                                Text("Download")
                                Spacer(minLength: Space.m)
                                if let room = location?.room { Text(room).fontWeight(.regular).monospacedDigit() }
                            }
                        } footer: {
                            Text("Models download to \(host) and stay there. A download goes on when you close this.")
                        }
                    }
                    if !blocked.isEmpty {
                        Section("Can\u{2019}t Run on \(host)") {
                            ForEach(blocked) { m in title(m.name, detail: m.blocked.map { Text($0) }).foregroundStyle(.secondary) }
                        }
                    }
                }
                if !conversation.effortLevels.isEmpty { editionSection }
                if conversation.agent.modelStorage != nil {
                    Section {
                        Button { choosingLocation = true } label: {
                            HStack(spacing: Space.s) {
                                Text("Model Location")
                                Spacer(minLength: Space.m)
                                if let location {
                                    Text(location.name(of: location.folder)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .formStyle(.grouped)
            .sheetForm()
            .navigationTitle("Model")
            .navigationDestination(isPresented: $choosingLocation) {
                if let storage = conversation.agent.modelStorage {
                    ModelLocationView(storage: storage, agent: conversation.agent, host: conversation.host) {
                        Task {
                            await readLocation()
                            await conversation.loadModels()
                        }
                    }
                }
            }
            .alert("Delete \(askingToDelete?.name ?? "")?", isPresented: Binding(presenting: $askingToDelete), presenting: askingToDelete) { m in
                Button("Delete", role: .destructive) { delete(m) }
                Button("Cancel", role: .cancel) {}
            } message: { m in
                Text("This deletes its files\(m.detail.map { " (\($0))" } ?? "") from \(host). You can download it again.")
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task { await follow() }
        .task {
            #if DEBUG
            if DebugFlag.demoModelLocation.value == "delete" {
                try? await Task.sleep(for: .seconds(2))
                askingToDelete = models.last(where: \.onMachine)
            } else if DebugFlag.demoModelLocation.isSet, DebugFlag.demoModelLocation.value != "list" { try? await Task.sleep(for: .seconds(1)); choosingLocation = true }
            #endif
            await readLocation()
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 480, minHeight: 520, idealHeight: 620)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    // MARK: - Rows

    /// A model on the machine: the row switches to it, and the ones the chat doesn't run can go.
    private func installed(_ m: AgentModel) -> some View {
        let current = conversation.isCurrent((m.id, m.name))
        return HStack(spacing: Space.m) {
            Button {
                guard !current else { return }
                Task { await conversation.setModel(m.id) }
                dismiss()
            } label: {
                HStack(spacing: Space.m) {
                    title(m.name, detail: notDeleted[m.id].map { Text($0).foregroundStyle(Theme.attention) } ?? m.detail.map { Text($0) })
                    Spacer(minLength: Space.m)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(deleting.contains(m.id))
            .accessibilityAddTraits(current ? .isSelected : [])
            Group {
                if current {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                } else if deleting.contains(m.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Button { askingToDelete = m } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.secondary)
                            .frame(width: DownloadRing.size, height: DownloadRing.size)
                            .contentShape(Rectangle().inset(by: -Space.s))
                    }
                    .buttonStyle(.plain)
                    .help("Delete \(m.name)")
                    .accessibilityLabel("Delete \(m.name)")
                }
            }
            .frame(width: DownloadRing.size)
        }
    }

    /// A model to download: a small button, then its progress. Once it's here, it's in the list above.
    private func downloadable(_ m: AgentModel) -> some View {
        let download = downloads[m.id]
        let waiting = starting.contains(m.id)
        return HStack(spacing: Space.m) {
            title(m.name, detail: detail(m, download, waiting: waiting))
            Spacer(minLength: Space.m)
            if waiting || download?.isRunning == true {
                Button { cancel(m.id) } label: { DownloadRing(fraction: download?.fraction) }
                    .buttonStyle(.plain)
                    .help("Stop downloading \(m.name)")
                    .accessibilityLabel("Stop downloading \(m.name)")
                    .accessibilityValue(download?.fraction.map { "\(Int($0 * 100)) percent" } ?? "Starting")
            } else {
                let retry = download?.state == .failed || failedToStart.contains(m.id)
                Button { start(m) } label: {
                    Image(systemName: retry ? "arrow.clockwise.circle" : "arrow.down.circle")
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .frame(width: DownloadRing.size, height: DownloadRing.size)
                        .contentShape(Rectangle().inset(by: -Space.s))
                }
                .buttonStyle(.plain)
                .help(retry ? "Try downloading \(m.name) again" : "Download \(m.name)")
                .accessibilityLabel(retry ? "Try downloading \(m.name) again" : "Download \(m.name)")
            }
        }
    }

    private func title(_ name: String, detail: Text?) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(name)
            if let detail {
                // Darker than the system's secondary gray, which is hard to read this small.
                detail.font(.footnote).monospacedDigit().foregroundStyle(Color.primary.opacity(0.65))
            }
        }
    }

    private func detail(_ m: AgentModel, _ download: ModelDownload?, waiting: Bool) -> Text? {
        if failedToStart.contains(m.id) { return Text("The download didn't start.").foregroundStyle(Theme.attention) }
        guard let download, !waiting || download.isRunning else { return waiting ? Text("Starting…") : m.detail.map { Text($0) } }
        switch download.state {
        case .downloading:
            if let done = download.completed, let total = download.total, total > 0 {
                return Text("\(Self.bytes(done)) of \(Self.bytes(total))")
            }
            return Text(m.detail.map { "Downloading \($0)…" } ?? "Downloading…")
        case .verifying: return Text("Checking…")
        case .failed: return Text(download.error ?? "The download stopped.").foregroundStyle(Theme.attention)
        case .done, .cancelled: return m.detail.map { Text($0) }
        }
    }

    private static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    // MARK: - Edition

    private var editionSection: some View {
        Section {
            Picker(conversation.effortTitle, selection: Binding(
                get: { conversation.effortName?.lowercased() ?? "" },
                set: { level in Task { await conversation.setEffort(level) } })) {
                ForEach(conversation.effortLevels, id: \.self) { Text($0.capitalized).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        } header: {
            Text(conversation.effortTitle)
        } footer: {
            Text("Silver is the faster edition. Standard is the 4-bit one. A download takes the edition picked here.")
        }
    }

    // MARK: - Downloads

    private func readLocation() async {
        guard let storage = conversation.agent.modelStorage else { return }
        location = await ModelLocations.read(storage, on: conversation.host)
    }

    private func start(_ m: AgentModel) {
        guard let catalog = conversation.catalog else { return }
        failedToStart.remove(m.id)
        starting.insert(m.id)
        let standard = conversation.effortName?.lowercased() == "standard"
        Task {
            if await !catalog.download(m.id, standard: standard, on: conversation.host) {
                starting.remove(m.id)
                failedToStart.insert(m.id)
            }
        }
    }

    private func delete(_ m: AgentModel) {
        guard let catalog = conversation.catalog else { return }
        notDeleted[m.id] = nil
        deleting.insert(m.id)
        Task {
            notDeleted[m.id] = await catalog.delete(m.id, on: conversation.host)
            // New Session's saved list for the machine still has it.
            UserDefaults.standard.removeObject(forKey: DefaultsKey.newSessionModels(host: host, agent: conversation.agent.kind.rawValue))
            await conversation.loadModels()
            deleting.remove(m.id)
            await readLocation()
        }
    }

    private func cancel(_ id: String) {
        guard let catalog = conversation.catalog else { return }
        starting.remove(id)
        downloads[id] = nil
        Task { await catalog.cancelDownload(id, on: conversation.host) }
    }

    /// Reads the machine's downloads while the sheet shows: every second while one runs, else
    /// every few. A download that finished brings the model list again, which now has it here. The
    /// list alone says what's here: a finished download's record stays after its files are removed.
    private func follow() async {
        guard let catalog = conversation.catalog else { return }
        await conversation.loadModels()
        while !Task.isCancelled {
            if let found = await catalog.downloads(on: conversation.host) {
                let finished = found.contains { $0.value.state == .done && (starting.contains($0.key) || downloads[$0.key]?.isRunning == true) }
                if finished {
                    await conversation.loadModels()
                    await readLocation()
                }
                withAnimation(Motion.quick) {
                    downloads = found.filter { $0.value.state != .done }
                    starting.subtract(downloads.keys)
                    starting.subtract(models.filter(\.onMachine).map(\.id))
                }
            }
            let busy = !starting.isEmpty || downloads.values.contains(where: \.isRunning)
            try? await Task.sleep(for: .seconds(busy ? 1 : 5))
        }
    }
}

/// A download's progress as a ring around a stop square, spinning while its size isn't known.
private struct DownloadRing: View {
    static let size: CGFloat = 26
    let fraction: Double?

    var body: some View {
        ZStack {
            if let fraction {
                Circle().stroke(Theme.track, lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: max(0.03, fraction))
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.9), value: fraction)
            } else {
                MovingLayer(drawing: .ring, color: Theme.accent, lineWidth: 2.5)
            }
            RoundedRectangle(cornerRadius: 1.5)
                .fill(.tint)
                .frame(width: 8, height: 8)
        }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Circle())
    }
}

import SwiftUI

/// What the session's machine does on its own at set times: each task with when it runs next and
/// how it went, and a form for a new one.
struct SchedulesSheet: View {
    let conversation: Conversation
    @Environment(\.dismiss) private var dismiss
    @State private var tasks: [ScheduledTask]?
    @State private var failed = false
    @State private var path: [Page] = []

    enum Page: Hashable { case new, task(String) }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Scheduled Tasks")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { CancelButton(title: "Close") { dismiss() } }
                    if tasks?.isEmpty == false {
                        ToolbarItem(placement: .primaryAction) { Button("New Task", systemImage: "plus") { path.append(.new) } }
                    }
                }
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .new: NewTaskPage(conversation: conversation) { path = []; Task { await load() } }
                    case .task(let id):
                        if let task = tasks?.first(where: { $0.id == id }) {
                            TaskPage(conversation: conversation, task: task, reload: load) { path = [] }
                        }
                    }
                }
        }
        .task {
            // A running task ends on its own, so the list is read again while it shows.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(tasks?.contains(where: \.running) == true ? 3 : 20))
            }
        }
        #if DEBUG
        .onAppear { if let page = DebugFlag.demoSchedulePage.value { path = [page == "new" ? .new : .task(page)] } }
        #endif
        #if os(macOS)
        .frame(width: 520, height: 560)
        .onExitCommand { dismiss() }
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    @ViewBuilder private var content: some View {
        if let tasks, !tasks.isEmpty {
            Form {
                Section {
                    ForEach(tasks) { task in NavigationLink(value: Page.task(task.id)) { TaskRow(task: task) } }
                } footer: {
                    Text("Tasks run on \(conversation.host.name) while it\u{2019}s awake, with Swarm open or closed.")
                }
            }
            .formStyle(.grouped)
            .sheetForm()
        } else if tasks != nil {
            EmptyState("Nothing scheduled", symbol: "calendar.badge.clock",
                       message: "\(conversation.host.name) can do something for you at set times, such as sum up what changed in a folder every morning.") {
                EmptyStateButton(title: "New Task", symbol: "plus") { path.append(.new) }
            }
        } else if failed {
            EmptyState("Couldn\u{2019}t read the tasks", symbol: "wifi.exclamationmark", message: "\(conversation.host.name) didn\u{2019}t answer.") {
                EmptyStateSecondaryButton(title: "Try Again", symbol: "arrow.clockwise") { Task { await load() } }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load() async {
        let found = await conversation.scheduledTasks()
        // A machine that misses one read keeps what it showed.
        if let found { withAnimation(Motion.quick) { tasks = found } }
        failed = found == nil && tasks == nil
    }
}

private struct TaskRow: View {
    let task: ScheduledTask

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(task.name).lineLimit(2)
            HStack(spacing: Space.xs) {
                if task.running { ProgressView().controlSize(.mini) }
                Text(status).foregroundStyle(task.failed && !task.running ? AnyShapeStyle(Theme.attention) : AnyShapeStyle(.secondary))
            }
            .font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var status: String {
        if task.running { return "Running now" }
        if !task.enabled { return "\(task.scheduleSummary) · Paused" }
        if task.failed { return "\(task.scheduleSummary) · Last run failed" }
        return task.scheduleSummary
    }
}

/// One task: what it's asked, when it runs, how its runs went, and what you can do with it.
private struct TaskPage: View {
    let conversation: Conversation
    let task: ScheduledTask
    let reload: () async -> Void
    let removed: () -> Void
    @State private var runs: [ScheduledRun]?
    @State private var problem: String?
    @State private var confirmingRemoval = false

    var body: some View {
        Form {
            Section {
                Text(task.prompt).textSelection(.enabled)
            }
            Section {
                LabeledContent("Runs", value: task.scheduleSummary)
                if task.enabled, let next = task.next { LabeledContent("Next") { Text(next, format: .relative(presentation: .named)) } }
                if let dir = task.dir { LabeledContent("Folder", value: (dir as NSString).lastPathComponent) }
                LabeledContent("Files", value: task.readOnly ? "Reads only" : "Reads and edits")
            }
            Section {
                if task.running {
                    Button("Stop") { act(.cancel) }
                } else {
                    Button("Run Now") { act(.run) }
                }
                Button(task.enabled ? "Pause" : "Resume") { act(task.enabled ? .pause : .resume) }
                Button("Delete Task", role: .destructive) { confirmingRemoval = true }
            } footer: {
                if let problem { Text(problem).foregroundStyle(Theme.attention) }
            }
            if let runs, !runs.isEmpty {
                Section("Results") { ForEach(runs) { RunRow(run: $0) } }
            }
        }
        .formStyle(.grouped)
        .sheetForm()
        .navigationTitle("Task")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: task.running) { runs = await conversation.runs(of: task) }
        .confirmationDialog("Delete this task?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Delete Task", role: .destructive) { act(.remove) }
        } message: {
            Text("\(conversation.host.name) stops running it.")
        }
    }

    private func act(_ action: DesertAntSchedules.Action) {
        Haptics.confirm()
        Task {
            problem = await conversation.perform(action, on: task)
            guard problem == nil else { return }
            if action == .remove { removed() }
            // The machine marks a run as begun a moment after it starts.
            if action == .run { try? await Task.sleep(for: .seconds(1)) }
            await reload()
        }
    }
}

/// A run's date and how it went, opening to all it wrote.
private struct RunRow: View {
    let run: ScheduledRun
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            InlineMarkdown(run.output.isEmpty ? run.error ?? "Nothing was written." : run.output)
                .font(.subheadline)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            LabeledContent(run.date.formatted(date: .abbreviated, time: .shortened)) {
                switch run.status {
                case "ok": Text("Done")
                case "cancelled": Text("Stopped")
                default: Text("Failed").foregroundStyle(Theme.attention)
                }
            }
        }
    }
}

private struct NewTaskPage: View {
    let conversation: Conversation
    let added: () -> Void
    @State private var prompt = ""
    @State private var timing = TaskTiming(date: Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now) ?? .now)
    @State private var writable = false
    @State private var saving = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Task", text: $prompt, prompt: Text("Sum up what changed in this folder since yesterday"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(3...8)
                    .focused($focused)
            } header: {
                Text("What should it do?")
            }
            Section {
                Picker("Repeat", selection: $timing.repeats) {
                    ForEach(TaskTiming.Repeat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                switch timing.repeats {
                case .hourly: EmptyView()
                case .once: DatePicker("When", selection: $timing.date, in: Date.now...)
                case .weekly:
                    Picker("Day", selection: weekday) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                    time
                case .daily, .weekdays: time
                }
            } footer: {
                if timing.repeats != .once, timing.repeats != .hourly { Text("On \(conversation.host.name)\u{2019}s clock.") }
            }
            Section {
                Toggle(isOn: $writable) {
                    Text("Edit Files")
                    Text("Without asking, since you may not be there.")
                }
            } footer: {
                VStack(alignment: .leading, spacing: Space.s) {
                    if let folder = conversation.workingFolder { Text("Works in \((folder as NSString).lastPathComponent), with this chat\u{2019}s model.") }
                    if let problem { Text(problem).foregroundStyle(Theme.attention) }
                }
            }
        }
        .formStyle(.grouped)
        .sheetForm()
        .navigationTitle("New Task")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add", action: add)
                    .disabled(saving || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear { focused = true }
        .task { if conversation.catalogModels == nil { await conversation.loadModels() } }
    }

    private var time: some View { DatePicker("Time", selection: $timing.date, displayedComponents: .hourAndMinute) }

    private var weekday: Binding<Int> {
        Binding(get: { Calendar.current.component(.weekday, from: timing.date) }, set: { day in
            let calendar = Calendar.current
            timing.date = calendar.date(byAdding: .day, value: day - calendar.component(.weekday, from: timing.date), to: timing.date) ?? timing.date
        })
    }

    private func add() {
        saving = true
        Task {
            problem = await conversation.addTask(prompt.trimmingCharacters(in: .whitespacesAndNewlines), timing: timing, writable: writable)
            saving = false
            guard problem == nil else { return }
            Haptics.confirm()
            added()
        }
    }
}

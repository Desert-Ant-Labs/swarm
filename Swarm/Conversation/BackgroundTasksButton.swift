import SwiftUI

/// One line under the composer: how much runs in the background, then the agent's first
/// footer line, cut short. Opens the list: each task, how long it has run, and its output.
struct BackgroundTasksButton: View {
    let conversation: Conversation
    @State private var showing = false

    var body: some View {
        let count = conversation.backgroundWorkCount
        Button {
            #if os(iOS)
            conversation.sheet = .background
            #else
            showing = true
            #endif
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: "circle.dotted")
                    .imageScale(.small)
                Text(Self.summary(count: count, footer: conversation.shownFooter))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(ChatStyle.font(13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(conversation.shownFooter.joined(separator: "\n"))
        .accessibilityLabel("\(count) background tasks")
        #if os(macOS)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            BackgroundTasksList(conversation: conversation) { showing = false }
        }
        #endif
    }

    /// "12 in background · general-purpose: waiting on 9 shells": the count, then the first
    /// line that says more than the count, without the terminal's marks and wide gaps.
    nonisolated static func summary(count: Int, footer: [String]) -> String {
        let detail = footer.lazy
            .filter { $0.range(of: #"^\d+ background tasks?$"#, options: .regularExpression) == nil }
            .map { line in
                line.replacing(/^[◯○◉●⏺]\s*/, with: "")
                    .replacing(/\s{2,}/, with: ": ", maxReplacements: 1)
                    .replacing(/\s+/, with: " ")
            }
            .first { !$0.isEmpty }
        let lead = count > 0 ? "\(count) in background" : nil
        return [lead, detail].compactMap { $0 }.joined(separator: " · ")
    }
}


#if os(iOS)
/// The background work as a sheet on iPhone and iPad.
struct BackgroundTasksSheet: View {
    let conversation: Conversation

    var body: some View {
        NavigationStack {
            BackgroundTasksList(conversation: conversation) { conversation.sheet = nil }
                .navigationTitle("Background")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        ConfirmButton("Done") { conversation.sheet = nil }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif

private struct BackgroundTasksList: View {
    #if os(iOS)
    /// A sheet's roomier rhythm: between sections, between rows, and inside a row.
    private static let sectionGap = Space.xl, rowGap = Space.l, lineGap = Space.xs
    #else
    private static let sectionGap = Space.m, rowGap = Space.s, lineGap = Space.xxs
    #endif
    let conversation: Conversation
    var onOpen: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let running = conversation.runningTasks, finished = conversation.finishedTasks
        ScrollView {
            VStack(alignment: .leading, spacing: Self.sectionGap) {
                if !conversation.activeAgents.isEmpty {
                    VStack(alignment: .leading, spacing: Self.rowGap) {
                        Text("Agents").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(conversation.activeAgents, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                                Image(systemName: "sparkles").foregroundStyle(.secondary).frame(width: Size.menuIcon)
                                Text(line).lineLimit(2)
                            }
                        }
                    }
                }
                if !running.isEmpty { section("Running", running) }
                if !finished.isEmpty { section("Finished", finished) }
            }
            .padding(Space.l)
        }
        #if os(macOS)
        .frame(width: 380)
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
        #else
        .frame(maxWidth: .infinity, alignment: .leading)
        .scrollEdgeEffectStyle(.soft, for: .top)
        #endif
    }

    @ViewBuilder private func section(_ title: String, _ tasks: [BackgroundTask]) -> some View {
        VStack(alignment: .leading, spacing: Self.rowGap) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(tasks) { task in row(task) }
        }
    }

    private func row(_ task: BackgroundTask) -> some View {
        Button {
            guard let file = task.outputFile else { return }
            onOpen()
            model.files.open(file: file, for: conversation.session.id, host: conversation.host)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Image(systemName: symbol(task))
                    .foregroundStyle(task.status == .failed ? Theme.attention : .secondary)
                    .frame(width: Size.menuIcon)
                VStack(alignment: .leading, spacing: Self.lineGap) {
                    Text(task.title).lineLimit(2)
                        .foregroundStyle(task.isRunning ? .primary : .secondary)
                    Text(detail(task)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if task.outputFile != nil {
                    Image(systemName: "doc.text").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(task.outputFile == nil)
        .help(task.outputFile == nil ? "" : "Open output")
    }

    private func symbol(_ task: BackgroundTask) -> String {
        switch task.kind {
        case .shell: "terminal"
        case .agent: "sparkles"
        case .monitor: "eye"
        case .other: "gearshape"
        }
    }

    private func detail(_ task: BackgroundTask) -> String {
        let kind = switch task.kind {
        case .shell: "Shell"
        case .agent: "Agent"
        case .monitor: "Monitor"
        case .other: "Task"
        }
        switch task.status {
        case .running:
            guard let start = task.startedAt else { return kind }
            return "\(kind) · running \(Duration.seconds(Date.now.timeIntervalSince(start)).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))"
        case .completed, .failed, .stopped:
            let word = task.status == .completed ? "done" : task.status == .failed ? "failed" : "stopped"
            guard let end = task.finishedAt else { return "\(kind) · \(word)" }
            return "\(kind) · \(word) \(end.formatted(.relative(presentation: .named)))"
        }
    }
}

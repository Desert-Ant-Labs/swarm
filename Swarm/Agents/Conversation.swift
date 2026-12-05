import Foundation
import Observation
import os
import SwiftUI

/// An agent's conversation in a tmux session, read from its transcript on the host.
/// Follows the file, pages back through history, and sends through the pane.
@MainActor
@Observable
final class Conversation: TranscriptBuilder {
    private enum Timing {
        static let pollInterval: Duration = .milliseconds(1500)
        static let relocateInterval: TimeInterval = 8
        static let usageInterval: TimeInterval = 10
        static let accountInterval: TimeInterval = 600
        static let commandsInterval: TimeInterval = 60
        static let newConversationWindow: TimeInterval = 30
        static let pendingExpiry: TimeInterval = 30 * 60
        static let pendingStuckAfter: TimeInterval = 15
        static let afterCode: Duration = .milliseconds(500)
        static let afterInterrupt: Duration = .milliseconds(700)
        static let afterChoice: Duration = .milliseconds(400)
        static let afterKey: Duration = .milliseconds(300)
        static let menuKeyPause: Double = 0.1
    }

    private enum Limits {
        static let imagesPerStep = 4
        static let toolResultCharacters = 6000
        static let screenLinesRead = 30
        static let screenTailLines = 10
        /// Text read when a conversation opens: enough to fill the view, small enough to parse at once.
        static let initialWindowBytes: UInt64 = 256 * 1024
        /// Text read each time earlier messages load.
        static let historyWindowBytes: UInt64 = 768 * 1024
    }

    /// The agent's working directory from its transcript, often deeper than the
    /// session's. Older history never overrides a newer one.
    private(set) var agentFolder: String?
    func workingDirectory(_ path: String) {
        guard !readingHistory || agentFolder == nil, path != agentFolder else { return }
        agentFolder = path
    }

    func settings(model: String?, effort: String?, permissions: String?) {
        guard !readingHistory || screenModel == nil else { return }
        if let model, model != screenModel { screenModel = model }
        if let effort, effort != screenEffort { screenEffort = effort }
        if let permissions, permissions != self.permissions { self.permissions = permissions }
    }

    /// Merges news of a task. A finished task never goes back to running, since history
    /// read later holds its start.
    func backgroundTask(_ id: String, _ update: BackgroundTask.Update) {
        var task = tasks[id] ?? BackgroundTask(id: id, kind: .other, title: "Background task", status: .running)
        if let kind = update.kind, kind != .other || task.kind == .other { task.kind = kind }
        if let title = update.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { task.title = title }
        if let file = update.outputFile { task.outputFile = file }
        if let status = update.status, !(status == .running && !task.isRunning && tasks[id] != nil) {
            task.status = status
            if status != .running { task.finishedAt = task.finishedAt ?? update.at }
        }
        if update.status == .running || tasks[id] == nil {
            if let at = update.at, task.startedAt.map({ at < $0 }) ?? true { task.startedAt = at }
        }
        if tasks[id] != task { tasks[id] = task }
    }

    let host: Host
    let session: TmuxSession
    let agent: any AgentPlugin
    private let source: any TranscriptSource

    private(set) var items: [ChatItem] = []
    private(set) var title: String?
    private(set) var loading = true
    private(set) var error: String?
    /// The agent hasn't written a transcript for this session (yet).
    private(set) var notFound = false
    private(set) var prompt: AgentPrompt?
    private(set) var signIn: AgentSignIn?
    private(set) var working = false
    /// The agent's suggested next message, shown dim in its empty input box.
    private(set) var suggestion: String?
    /// The last terminal lines without blanks and borders, shown when the agent waits
    /// on something the prompt card can't read.
    private(set) var screenTail: [String] = []
    /// Subagents the agent's footer lists as running now.
    private(set) var activeAgents: [String] = []
    /// The agent's own count of background tasks.
    private(set) var backgroundCount = 0
    /// The lines under the agent's input box.
    private(set) var footer: [String] = []
    /// How freely the agent acts, from its footer.
    private(set) var mode: AgentMode?
    /// The model and effort from the agent's screen or transcript, for agents without a status line.
    private(set) var screenModel: String?
    private(set) var screenEffort: String?
    /// Permissions the transcript records, such as Codex's approval and sandbox policy.
    private(set) var permissions: String?

    /// The model to show: the status line's, else the screen's or transcript's.
    var modelName: String? { usage?.model ?? screenModel }
    var effortName: String? { usage?.effort ?? screenEffort }
    /// Messages sent from here that the transcript doesn't show yet.
    private(set) var pending: [PendingMessage] = []
    /// Messages that arrived in the transcript in place of one shown as pending: they take its
    /// place as it goes, without an entrance of their own.
    @ObservationIgnored private(set) var tookPendingPlace: Set<String> = []
    /// An answer to the question card is on its way.
    private(set) var isAnswering = false
    /// Material handed to the composer for a reply, which the composer takes.
    var replyWith: ReplyMaterial?
    /// The sheet open over the conversation on iPhone and iPad. Held here, not in the footer
    /// buttons, since the footer comes and goes with the keyboard and would take the sheet with it.
    var sheet: ConversationSheet?
    /// A message didn't get through: the send failed, or the agent idles with it unread
    /// because a terminal menu took the keys. Shown as a dot on the terminal button.
    private(set) var blocked = false
    @ObservationIgnored private var sendFailed = false


    @ObservationIgnored private(set) var conversationID: String?
    private(set) var usage: SessionUsage?
    private(set) var account: AgentAccount?
    private(set) var todos: [Todo] = []
    /// What the agent runs in the background, by task id.
    private(set) var tasks: [String: BackgroundTask] = [:]

    /// Running tasks, oldest first; ones started over a day ago are taken as gone.
    var runningTasks: [BackgroundTask] {
        tasks.values.filter { $0.isRunning && ($0.startedAt.map { Date.now.timeIntervalSince($0) < 86_400 } ?? true) }
            .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
    }

    /// The footer as shown: Claude's terminal cuts each running agent's line to its pane's
    /// width ("general-purpose  Read… 39s"), so those lines come from the transcript instead,
    /// with each agent's whole description and how long it has run.
    var shownFooter: [String] {
        let agents = runningTasks.filter { $0.kind == .agent }
        guard !agents.isEmpty else { return footer }
        let isAgentLine: (String) -> Bool = { $0.hasPrefix("◯ ") || $0.hasPrefix("○ ") || $0.hasPrefix("◉ ") }
        guard let first = footer.firstIndex(where: isAgentLine) else { return footer }
        let lines = agents.map { task -> String in
            let time = task.startedAt.map { Duration.seconds(Date.now.timeIntervalSince($0)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)) }
            return "◯ " + task.title + (time.map { "  " + $0 } ?? "")
        }
        var out = footer.filter { !isAgentLine($0) }
        out.insert(contentsOf: lines, at: min(first, out.count))
        return out
    }

    /// Anything running beside the conversation: background tasks or subagents.
    var hasBackgroundWork: Bool { !footer.isEmpty || !runningTasks.isEmpty || !activeAgents.isEmpty || backgroundCount > 0 }

    /// How many things run beside the conversation: the agent's own count, which includes
    /// its subagents, or the app's count when that is larger.
    var backgroundWorkCount: Int { max(runningTasks.count + activeAgents.count, backgroundCount) }

    /// The latest finished tasks, newest first.
    var finishedTasks: [BackgroundTask] {
        Array(tasks.values.filter { !$0.isRunning }
            .sorted { ($0.finishedAt ?? $0.startedAt ?? .distantPast) > ($1.finishedAt ?? $1.startedAt ?? .distantPast) }
            .prefix(5))
    }
    private(set) var slashCommands: [SlashCommand] = []

    @ObservationIgnored private var path: String?
    @ObservationIgnored private var pane: String?
    @ObservationIgnored private var parser: any TranscriptParser
    @ObservationIgnored private var offset: UInt64 = 0
    @ObservationIgnored private var toolIndex: [String: Int] = [:]
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// The latest send; each send waits for the one before, so messages go out in order.
    @ObservationIgnored private var lastSend: Task<Void, Never>?
    @ObservationIgnored private var lastUsageRead = Date.distantPast
    @ObservationIgnored private var lastAccountRead = Date.distantPast
    @ObservationIgnored private var lastCommandsRead = Date.distantPast
    @ObservationIgnored private var readingCommands = false
    /// The plan limits last read from any host, for hosts that have none yet.
    /// The latest plan limits per agent, since each agent's plan has its own.
    static var accountLimits: [AgentKind: [SessionUsage.Limit]] = [:]
    /// When the transcript was last located; repeated periodically since `/clear`
    /// starts a new file.
    @ObservationIgnored private var lastLocate = Date.distantPast
    /// When a command was sent. For a short while after, a newer transcript beside the
    /// current one counts as this session's new conversation.
    @ObservationIgnored private var commandSentAt: Date?

    /// How much of a long transcript to read on open.
    private let initialWindow = Limits.initialWindowBytes
    /// The file offset where shown items begin; 0 once the whole conversation is in.
    @ObservationIgnored private var historyStart: UInt64 = 0
    private(set) var hasEarlier = false
    private(set) var loadingEarlier = false
    @ObservationIgnored private(set) var readingHistory = false
    /// When the transcript line being read was recorded.
    @ObservationIgnored private var readingDate: Date?

    init?(host: Host, session: TmuxSession) {
        guard let agent = session.agent, let source = agent.transcripts else { return nil }
        self.host = host
        self.session = session
        self.agent = agent
        self.source = source
        parser = source.makeParser()
        Logger.conversation.notice("made for \(session.id, privacy: .public)")
    }

    /// tmux commands for the registry's pane, or the session's active pane.
    private var tmux: TmuxCommand { TmuxCommand(session, pane: pane) }
    private var input: PaneInput { PaneInput(host: host, tmux: tmux, source: source) }

    // MARK: - Following

    /// The views showing the conversation. SwiftUI can show a new view before the old one goes,
    /// so the old one's stop came after the new one's start and left nothing polling.
    @ObservationIgnored private var watchers = 0

    /// Follows the conversation while any view shows it.
    func start() {
        #if DEBUG
        if DemoMode.isOn { return }
        #endif
        watchers += 1
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                try? await Task.sleep(for: Timing.pollInterval)
            }
        }
    }

    /// A view showing the conversation went: polling stops with the last one.
    func stop() {
        watchers = max(watchers - 1, 0)
        guard watchers == 0 else { return }
        end()
    }

    /// Stops following it, whoever shows it: the session ended or changed.
    func end() {
        watchers = 0
        pollTask?.cancel()
        pollTask = nil
    }

    private func poll() async {
        do {
            if path == nil || Date.now.timeIntervalSince(lastLocate) > Timing.relocateInterval { try await locate() }
            update(\.notFound, to: path == nil)
            guard let path else {
                // No transcript yet: a new conversation, not a failure.
                await readScreen()
                update(\.error, to: nil)
                update(\.loading, to: false)
                return
            }
            try await readNew(from: path)
            update(\.loading, to: false)
            updateBlocked()
            let usage = Date.now.timeIntervalSince(lastUsageRead) > Timing.usageInterval
            let account = Date.now.timeIntervalSince(lastAccountRead) > Timing.accountInterval
            let commands = lastCommandsRead == .distantPast
            await withTaskGroup(of: Void.self) { group in
                if usage { group.addTask { await self.readUsage() } }
                if account { group.addTask { await self.readAccount() } }
                if commands { group.addTask { await self.readCommands() } }
                group.addTask { await self.readScreen() }
            }
            updateBlocked()
            update(\.error, to: nil)
        } catch is CancellationError {
            // The poll was stopped, or the connection went under a command: not a failure to
            // read, so what's shown stays and the next poll tries again.
        } catch {
            update(\.error, to: error.localizedDescription)
        }
        update(\.loading, to: false)
    }

    /// Writes only a changed value. Every write redraws the views that read the property,
    /// even of the same value, and a poll runs every 1.5 seconds.
    private func update<Value: Equatable>(_ property: ReferenceWritableKeyPath<Conversation, Value>, to value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }

    private func locate() async throws {
        defer { if let sent = commandSentAt, Date.now.timeIntervalSince(sent) > Timing.newConversationWindow { commandSentAt = nil } }
        var script = source.locateScript(session: session)
        if let sent = commandSentAt, let path, let newer = source.newerScript(than: path, since: sent) {
            script += "\n" + newer
        }
        let out = try await ConnectionPool.shared.runScript(script, on: host)
        lastLocate = .now
        let lines = out.split(separator: "\n", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard lines.count >= 3, lines[2].hasPrefix("/") else { return }
        conversationID = lines[0].isEmpty ? nil : lines[0]
        pane = lines[1].isEmpty ? nil : lines[1]
        var found = lines[2]
        if lines.count >= 4, lines[3].hasPrefix("/") { found = lines[3] }
        if let path, found != path {
            Logger.conversation.notice("\(self.session.id, privacy: .public): transcript \(path, privacy: .public) became \(found, privacy: .public), id \(lines[0], privacy: .public)")
            reset()
            title = nil; pending = []; todos = []; tasks = [:]
        }
        let isNew = path != found
        path = found
        if isNew { Task { await readAllTasks(in: found) } }
    }

    /// Tasks from the whole transcript, for ones started before the part read.
    private func readAllTasks(in file: String) async {
        let found = await source.backgroundTasks(in: file, on: host)
        guard path == file else { return }
        for (id, update) in found { backgroundTask(id, update) }
    }

    private func reset() {
        offset = 0; items = []; toolIndex = [:]; tookPendingPlace = []
        historyStart = 0; hasEarlier = false
        parser = source.makeParser()
    }

    /// Reads the whole lines the transcript gained since last time; starts over when the
    /// file shrank (rewritten or compacted).
    private func readNew(from path: String) async throws {
        if offset == 0 {
            try await readFirst(from: path)
            return
        }
        guard let (size, count, lines) = try await TranscriptFile.wholeLines(in: path, from: offset, on: host) else { return }
        if size < offset {
            Logger.conversation.notice("\(self.session.id, privacy: .public): transcript shrank to \(size) from \(self.offset)")
            reset()
            return
        }
        offset += count
        arrive(lines)
    }

    /// The first read: the transcript's recent end in one round trip.
    private func readFirst(from path: String) async throws {
        guard let (start, count, data) = try await TranscriptFile.recentEnd(of: path, window: initialWindow, on: host),
              offset == 0 else { return }
        historyStart = start
        offset = start + count
        hasEarlier = historyStart > 0
        ingest(data)
    }

    #if DEBUG
    fileprivate func loadDemoContent(_ data: Data, screen lines: [String]) {
        ingest(data)
        let read = agent.read(screen: lines)
        working = read.working
        prompt = read.prompt
        if read.prompt == nil { footer = read.footer; mode = read.mode }
        suggestion = DebugFlag.demoSuggestion.value
        screenModel = "Opus 5.5"
        screenEffort = "Medium"
        loading = false
        error = nil
    }
    #endif

    /// Lines that came in while the conversation shows, in one animation: the thread is pinned to
    /// its end, and outside one the rows above jumped up at once instead of moving.
    private func arrive(_ data: Data) {
        withAnimation(Motion.quick) { ingest(data) }
    }

    private func ingest(_ data: Data) {
        for line in data.split(separator: 0x0A) { parser.ingest(Data(line), into: self) }
    }

    /// Parses the history just above what's shown with its own parser and puts it in
    /// front. Skipped if the file changed meanwhile.
    func loadEarlier() async {
        guard hasEarlier, !loadingEarlier, let path else { return }
        loadingEarlier = true
        defer { loadingEarlier = false }
        let end = historyStart
        let read: (start: UInt64, data: Data)?
        do {
            read = try await TranscriptFile.wholeLines(in: path, before: end, window: Limits.historyWindowBytes, on: host)
        } catch {
            Logger.conversation.notice("\(self.session.id, privacy: .public): earlier history failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard let (newStart, data) = read, historyStart == end, self.path == path else {
            Logger.conversation.notice("\(self.session.id, privacy: .public): earlier history dropped, read \(read == nil ? "nothing" : "a changed file", privacy: .public)")
            return
        }
        Logger.conversation.debug("\(self.session.id, privacy: .public): earlier history \(newStart)..<\(end), \(data.count) bytes")
        let recent = items, keptTitle = title
        items = []; toolIndex = [:]
        readingHistory = true
        let history = source.makeParser()
        for line in data.split(separator: 0x0A) { history.ingest(Data(line), into: self) }
        readingHistory = false
        items += recent
        if let keptTitle { title = keptTitle }
        toolIndex = Dictionary(items.enumerated().compactMap { i, item in
            if case .tool(let t) = item.kind { (t.id, i) } else { nil }
        }, uniquingKeysWith: { _, b in b })
        historyStart = newStart
        hasEarlier = newStart > 0
    }

    // MARK: - TranscriptBuilder

    func title(_ title: String) { self.title = title }

    func lineDate(_ date: Date?) { readingDate = date }

    func user(_ text: String, images: [Data], id: String) {
        let arrival = !readingHistory && (!text.isEmpty || !images.isEmpty)
        if arrival, settles(text, images: images.count) { tookPendingPlace.insert(id) }
        items.append(ChatItem(id: id, kind: .user(text, images: images), date: readingDate))
        if arrival { settlePending(with: text, images: images.count) }
    }

    func imageSource(_ path: String) {
        guard !readingHistory, !path.isEmpty else { return }
        pending.removeAll { $0.text.contains(path) }
    }

    func assistant(_ text: String, id: String) { items.append(ChatItem(id: id, kind: .assistant(text), date: readingDate)) }

    func tool(_ call: ToolCall, id: String) {
        toolIndex[call.id] = items.count
        items.append(ChatItem(id: id, kind: .tool(call), date: readingDate))
    }

    /// Joins a result to its call. A message sent while the agent asked a question
    /// arrives as that question's result, so it settles the pending copy.
    func toolResult(of toolID: String, text: String, isError: Bool) {
        guard let index = toolIndex[toolID], index < items.count, case .tool(var call) = items[index].kind else { return }
        call.result = String(text.prefix(Limits.toolResultCharacters))
        call.isError = isError
        call.readAnswers()
        items[index].kind = .tool(call)
        if !readingHistory, !text.isEmpty, call.category == .question { settlePending(with: text, images: 0) }
    }

    func toolImages(of toolID: String, _ images: [Data]) {
        guard !images.isEmpty, let index = toolIndex[toolID], index < items.count, case .tool(var call) = items[index].kind else { return }
        call.images = Array(images.prefix(Limits.imagesPerStep))
        items[index].kind = .tool(call)
    }

    func event(_ text: String, id: String) { items.append(ChatItem(id: id, kind: .event(text), date: readingDate)) }
    func summary(_ text: String, id: String) { items.append(ChatItem(id: id, kind: .summary(text), date: readingDate)) }
    func skill(_ name: String, _ body: String, id: String) { items.append(ChatItem(id: id, kind: .skill(name, body), date: readingDate)) }
    func report(_ text: String, id: String) { items.append(ChatItem(id: id, kind: .report(text), date: readingDate)) }


    func plan(_ todos: [Todo]) {
        guard !readingHistory || self.todos.isEmpty, todos != self.todos else { return }
        self.todos = todos
    }

    /// Whether a message arriving with `text` and `images` is one of the pending ones.
    private func settles(_ text: String, images: Int) -> Bool {
        let arrived = Self.normalized(text)
        return pending.contains { Self.matches(sent: Self.normalized($0.text), arrived: arrived, images: images) }
    }

    /// Drops pending copies of a message that arrived. Matches either way round, since
    /// an agent may fold several queued messages into one.
    private func settlePending(with text: String, images: Int) {
        guard !pending.isEmpty else { return }
        let arrived = Self.normalized(text)
        pending.removeAll { p in
            Self.matches(sent: Self.normalized(p.text), arrived: arrived, images: images)
                || Date.now.timeIntervalSince(p.sentAt) > Timing.pendingExpiry
        }
    }

    /// A message of only images matches one that arrives with images and no text, since
    /// Claude Code turns the uploaded paths into inline images and drops the paths.
    private static func matches(sent: String, arrived: String, images: Int) -> Bool {
        if sent.isEmpty || arrived.isEmpty { return sent.isEmpty && arrived.isEmpty && images > 0 }
        return arrived.contains(sent) || sent.contains(arrived)
    }

    /// Text for matching sent against arrived, ignoring case, spacing, the agent's
    /// `<pasted_content>` wrapping and the paths of images uploaded with the message,
    /// which arrive as images instead.
    private static func normalized(_ s: String) -> String {
        s.replacingOccurrences(of: #"</?pasted_content[^>]*>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\S*/\.cache/swarm/image-\S+"#, with: " ", options: .regularExpression)
            .lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func updateBlocked() {
        let stuck = !working && pending.contains { Date.now.timeIntervalSince($0.sentAt) > Timing.pendingStuckAfter }
        let now = sendFailed || stuck
        if now != blocked { blocked = now }
    }

    // MARK: - Extras

    /// Plan limits belong to the account, so a host without fresh ones shows the
    /// latest read from any host.
    private func readUsage() async {
        lastUsageRead = .now
        guard let id = conversationID, var found = await source.usage(conversation: id, on: host) else { return }
        if !found.limits.isEmpty {
            Self.accountLimits[agent.kind] = found.limits
        } else if !found.onAPIKey, let shared = Self.accountLimits[agent.kind] {
            found = found.withLimits(shared)
        }
        if found != usage { usage = found }
    }

    private func readAccount() async {
        lastAccountRead = .now
        guard let found = await source.account(on: host), found != account else { return }
        account = found
    }

    /// Rereads slash commands at most once a minute, so new skills on the host show up.
    func refreshCommands() {
        guard Date.now.timeIntervalSince(lastCommandsRead) > Timing.commandsInterval else { return }
        Task { await readCommands() }
    }

    private func readCommands() async {
        guard !readingCommands else { return }
        readingCommands = true
        defer { readingCommands = false }
        lastCommandsRead = .now
        let found = await source.commands(project: session.path, on: host)
        if found != slashCommands { slashCommands = found }
    }

    // MARK: - Screen

    /// Captures the screen with styles, since a suggested reply is dim text in the
    /// agent's input box.
    private func readScreen() async {
        guard let out = try? await ConnectionPool.shared.run(tmux.capturePane(styled: true, last: Limits.screenLinesRead), on: host) else { return }
        let styled = out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let lines = styled.map(ScreenText.plain)
        let newSuggestion = agent.suggestion(styled: styled)
        if newSuggestion != suggestion { suggestion = newSuggestion }
        let screen = agent.read(screen: lines)
        if screen.working != working { working = screen.working }
        if screen.activeAgents != activeAgents { activeAgents = screen.activeAgents }
        if screen.backgroundCount != backgroundCount { backgroundCount = screen.backgroundCount }
        // A menu or permission dialog takes the input box's place, its border read as the
        // box's: keep the footer and mode from before it.
        if screen.prompt == nil {
            if screen.footer != footer { footer = screen.footer }
            if screen.mode != mode { mode = screen.mode }
        }
        if let m = screen.model, m != screenModel { screenModel = m }
        if let e = screen.effort, e != screenEffort { screenEffort = e }
        let tail = Array(lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.unicodeScalars.allSatisfy { "─━│┃╭╮╰╯ ".unicodeScalars.contains($0) } }
            .suffix(Limits.screenTailLines))
        if tail != screenTail { screenTail = tail }
        if screen.prompt != prompt { prompt = screen.prompt }
        if screen.signIn != signIn { signIn = screen.signIn }
    }

    // MARK: - Talking to the agent

    /// Sends a message or command through the pane. The message shows as pending at once;
    /// sends go one at a time, in order, so quick messages never paste into each other.
    func send(_ text: String) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let isCommand = source.isCommand(trimmed)
        // A question with a free-text row is open: the message is the answer, typed into that row
        // and submitted. Typed into the menu as a message, its letters went nowhere.
        if !isCommand, let other = prompt?.options.first(where: \.isFreeText) {
            if await answer(trimmed, in: other, finishingForm: true) { return }
            // Still open and not answered, another answer going out: the message goes back in the field.
            if prompt != nil { throw CancellationError() }
        }
        let echo = PendingMessage(text: trimmed, queued: working)
        if !isCommand { withAnimation(Motion.quick) { pending.append(echo) } }
        let previous = lastSend
        let (done, finish) = AsyncStream<Void>.makeStream()
        let turn = Task { for await _ in done {} }
        lastSend = turn
        defer { finish.finish() }
        await previous?.value
        do {
            try await input.send(trimmed, isCommand: isCommand)
            sendFailed = false
        } catch {
            pending.removeAll { $0.id == echo.id }
            sendFailed = true
            updateBlocked()
            throw error
        }
        if isCommand { lastLocate = .distantPast; commandSentAt = .now }
        await readScreen()
    }

    /// Enters a sign-in code into the agent's waiting field.
    func enterCode(_ code: String) async {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard await runKeys({ try await $0.enterCode(trimmed) }) else { return }
        signIn = nil
        try? await Task.sleep(for: Timing.afterCode)
        await readScreen()
    }

    func interrupt() async { await press(source.interruptKey) }

    /// Interrupts the agent so it takes up the queue, then Enter in case it put the
    /// queue back in its input box.
    func sendQueuedNow() async {
        await press(source.interruptKey)
        try? await Task.sleep(for: Timing.afterInterrupt)
        await press("Enter")
    }

    /// Takes queued messages back: one, or all of them. The agent keeps one queue, so taking
    /// one back recalls them all and queues the rest again, in order.
    func deleteQueued(_ message: PendingMessage? = nil) async {
        let keep = message.map { m in pending.filter { $0.id != m.id } } ?? []
        let length = pending.map(\.text.count).reduce(0, +) + max(pending.count - 1, 0) + 2
        var recalled = false
        guard await runKeys({ recalled = try await $0.recallQueue(length: length) }), recalled else { return }
        pending.removeAll()
        for m in keep { try? await send(m.text) }
        await readScreen()
    }

    /// Picks a menu choice with the keys the plugin gives.
    func choose(_ option: AgentPrompt.Option) async {
        await answering { prompt in
            guard let option = prompt.matching(option) else { return false }
            let keys = agent.keys(choosing: option, in: prompt)
            guard !keys.isEmpty else { return false }
            return await runKeys { try await $0.press(keys, pause: Timing.menuKeyPause) }
        }
    }

    /// Types an answer into the question's free-text row and submits it. False when it didn't
    /// go: the question closed, or another answer is on its way. `finishingForm`, for a message
    /// typed as the answer: when the question is one of several, the form goes in with it.
    @discardableResult
    func answer(_ text: String, in option: AgentPrompt.Option, finishingForm: Bool = false) async -> Bool {
        guard !text.isEmpty else { return false }
        var inForm = false
        let sent = await answering { prompt in
            guard let option = prompt.matching(option) else { return false }
            inForm = prompt.inForm
            // In the field a number key types itself, so it only moves there from another row.
            // With checkboxes a number key ticks its row and stays put, so arrows move there instead.
            let moving = prompt.cursorInField ? []
                : (option.key.isEmpty || prompt.isMultiSelect ? Array(prompt.arrowKeys(to: option).dropLast()) : [option.key])
            // Typing ticks a checkbox field, and Enter on it would untick it: its Submit row, under
            // it, moves on instead.
            let submit = prompt.isMultiSelect ? ["Down", "Enter"] : ["Enter"]
            return await runKeys { try await $0.answer(text, moving: moving, submit: submit) }
        }
        if sent, finishingForm, inForm { await submitForm() }
        return sent
    }

    /// Sends Claude's form after one answer, the others left unanswered, as a message answers
    /// the whole form: Tab steps to the review, whose first choice submits.
    private func submitForm() async {
        for _ in 0..<8 {
            guard let prompt, prompt.inForm else { return }
            if prompt.isReview {
                if let submit = prompt.options.first(where: { $0.label == "Submit answers" }) { await choose(submit) }
                return
            }
            guard await runKeys({ try await $0.press("Tab") }) else { return }
            try? await Task.sleep(for: Timing.afterChoice)
            await readScreen()
        }
    }

    /// Runs one answer at a time against the screen as it is now, not as last polled: a
    /// stale cursor or a second tap once sent number keys into the free-text field. The
    /// card stays, marked busy, until the screen shows the next question or none.
    @discardableResult
    private func answering(_ send: (AgentPrompt) async -> Bool) async -> Bool {
        guard !isAnswering else { return false }
        isAnswering = true
        defer { isAnswering = false }
        await readScreen()
        guard let prompt, await send(prompt) else { return false }
        try? await Task.sleep(for: Timing.afterChoice)
        await readScreen()
        return true
    }

    /// Steps through the agent's modes until the footer shows `target`, as Shift-Tab does
    /// by hand; gives up after a full cycle when the agent doesn't offer it.
    func setMode(_ target: AgentMode) async {
        guard let key = source.modeKey else { return }
        for _ in 0..<AgentMode.allCases.count {
            if mode == target { return }
            guard await runKeys({ try await $0.press(key) }) else { return }
            try? await Task.sleep(for: .milliseconds(350))
            await readScreen()
        }
    }

    func setModel(_ model: String) async {
        guard let command = source.modelCommand(model) else { return }
        try? await send(command)
    }

    /// Sets the effort by command, or by cycling until the footer shows it.
    func setEffort(_ level: String) async {
        if let command = source.effortCommand(level) {
            try? await send(command)
        } else if let key = source.effortCycleKey {
            for _ in 0..<max(source.effortLevels.count, 1) {
                if screenEffort?.lowercased() == level.lowercased() { return }
                guard await runKeys({ try await $0.press(key) }) else { return }
                try? await Task.sleep(for: .milliseconds(350))
                await readScreen()
            }
        }
    }

    func nextModel() async {
        guard let key = source.nextModelKey else { return }
        await press(key)
    }

    /// What can be switched from the app.
    var canSwitchMode: Bool { source.modeKey != nil }
    var models: [(name: String, title: String)] { source.models }
    var effortLevels: [String] { source.effortLevels }
    var canCycleModel: Bool { source.nextModelKey != nil }

    func press(_ key: String) async {
        guard await runKeys({ try await $0.press(key) }) else { return }
        prompt = nil
        try? await Task.sleep(for: Timing.afterKey)
        await readScreen()
    }

    /// Sends keys through the pane; on failure marks the conversation blocked and
    /// returns false.
    private func runKeys(_ keys: (PaneInput) async throws -> Void) async -> Bool {
        do {
            try await keys(input)
            return true
        } catch {
            sendFailed = true
            updateBlocked()
            return false
        }
    }
}

enum ConversationSheet: String, Identifiable {
    case settings, background
    var id: String { rawValue }
}

#if DEBUG
extension Conversation {
    /// Fills the conversation from a made-up transcript and screen, for demo mode.
    func loadDemo(transcript: String, screen: [String]) {
        loadDemoContent(Data(transcript.utf8), screen: screen)
    }

    /// Plays out a send as a live session shows it, for checking how the thread moves: the
    /// message pending, then the transcript bringing it, a tool and its result, and the reply.
    func demoSend(_ text: String) async {
        func line(_ json: [String: Any]) {
            if let data = try? JSONSerialization.data(withJSONObject: json) { arrive(data) }
        }
        let n = items.count
        withAnimation(Motion.quick) { pending.append(PendingMessage(text: text, queued: working)) }
        // The agent starts on it before the transcript has it, as Claude does.
        try? await Task.sleep(for: .seconds(0.5))
        working = true
        try? await Task.sleep(for: .seconds(0.7))
        line(["type": "user", "uuid": "send-\(n)-u", "message": ["role": "user", "content": text]])
        try? await Task.sleep(for: .seconds(1.5))
        line(["type": "assistant", "uuid": "send-\(n)-a1", "message": ["role": "assistant", "id": "send-\(n)-m1",
              "content": [["type": "text", "text": "Checking the settings tests first."]]]])
        try? await Task.sleep(for: .seconds(1.5))
        line(["type": "assistant", "uuid": "send-\(n)-t", "message": ["role": "assistant", "id": "send-\(n)-m2",
              "content": [["type": "tool_use", "id": "toolu_send\(n)", "name": "Bash", "input": ["command": "npm test -- settings"]]]]])
        try? await Task.sleep(for: .seconds(1.5))
        line(["type": "user", "uuid": "send-\(n)-r", "message": ["role": "user",
              "content": [["type": "tool_result", "tool_use_id": "toolu_send\(n)", "content": "13 passed", "is_error": false]]]])
        try? await Task.sleep(for: .seconds(1.5))
        line(["type": "assistant", "uuid": "send-\(n)-a2", "message": ["role": "assistant", "id": "send-\(n)-m3",
              "content": [["type": "text", "text": "All 13 settings tests still pass after the change."]]]])
        working = false
    }
}
#endif

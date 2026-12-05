import Citadel
import Foundation
import NIOCore
import Observation
import os
import SwiftUI

/// An agent's conversation in a tmux session, read from its transcript on the host.
/// Follows the file, pages back through history, and sends through the pane.
@MainActor
@Observable
final class Conversation {
    private enum Timing {
        static let pollInterval: Duration = .milliseconds(1500)
        /// How long polling stands in after the stream kept failing.
        static let streamRetry: TimeInterval = 60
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
        /// Streams in a row that may fail before polling takes over for good.
        static let streamAttempts = 3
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
    /// The items grouped into rows, kept here and regrouped from the first changed item, since
    /// the view grouped every item dozens of times per redraw.
    private(set) var blocks: [ChatBlock] = []
    /// Bumped whenever the blocks change, for views that act on a change.
    private(set) var blocksVersion = 0
    /// The index of each block's first item.
    @ObservationIgnored private var blockStarts: [Int] = []
    /// The first item changed since the blocks were last grouped.
    @ObservationIgnored private var dirtyFrom: Int?
    /// Image paths in the messages you sent, so a tool reading one doesn't show it again.
    @ObservationIgnored private(set) var sentImagePaths: Set<String> = []
    @ObservationIgnored private var unreadCache: (readTo: Double, version: Int, value: (id: String, count: Int)?)?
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
    private(set) var tasks: [String: BackgroundTask] = [:] {
        didSet { sortTasks() }
    }

    /// Running tasks, oldest first; ones started over a day ago are taken as gone. Sorted when
    /// the tasks change, not on every read: the footer and the background button read it often.
    private(set) var runningTasks: [BackgroundTask] = []
    /// The latest finished tasks, newest first.
    private(set) var finishedTasks: [BackgroundTask] = []

    private func sortTasks() {
        runningTasks = tasks.values.filter { $0.isRunning && ($0.startedAt.map { Date.now.timeIntervalSince($0) < 86_400 } ?? true) }
            .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
        finishedTasks = Array(tasks.values.filter { !$0.isRunning }
            .sorted { ($0.finishedAt ?? $0.startedAt ?? .distantPast) > ($1.finishedAt ?? $1.startedAt ?? .distantPast) }
            .prefix(5))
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

    private(set) var slashCommands: [SlashCommand] = []

    @ObservationIgnored private var path: String?
    @ObservationIgnored private var pane: String?
    @ObservationIgnored private var reader: TranscriptReader
    /// Bumped when the transcript starts over, so a parse begun before it is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var offset: UInt64 = 0
    @ObservationIgnored private var toolIndex: [String: Int] = [:]
    /// Results whose call isn't read yet: the first window can start between a call and its
    /// result, and the call comes in later with earlier history.
    @ObservationIgnored private var unmatchedResults: [String: UnmatchedResult] = [:]
    private struct UnmatchedResult {
        var text: String?
        var isError = false
        var images: [Data] = []
    }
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
        reader = TranscriptReader(source: source)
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
                // Once the transcript is found and read, one stream brings what's new; polling
                // takes over while the stream is down, and for good if it keeps failing.
                if self.mayStream, let path = self.path, self.offset > 0 {
                    await self.stream(path)
                    if Task.isCancelled { return }
                }
                await self.poll()
                try? await Task.sleep(for: Timing.pollInterval)
            }
        }
    }

    // MARK: - Streaming

    /// Streams that ended or failed before bringing anything, in a row.
    @ObservationIgnored private var streamFailures = 0
    @ObservationIgnored private var lastStreamFailure = Date.distantPast

    /// Streams fail in a row while the connection is down, as in the background, so polling
    /// takes over only for a while and the stream is tried again after.
    private var mayStream: Bool {
        streamFailures < Limits.streamAttempts || Date.now.timeIntervalSince(lastStreamFailure) > Timing.streamRetry
    }

    /// On the host: follows the transcript from an offset and the pane's screen, checking once
    /// a second. Prints `T offset count size` and the new whole lines, `P length` and the screen
    /// when it changed, `S size` when the file shrank, `G` when it's gone, and `H` every few quiet
    /// seconds. A write fails once the app is gone, and that ends it.
    private static let followScript = #"""
    $SIG{PIPE} = "IGNORE"; $| = 1;
    my ($f, $o, $cmd) = @ARGV; my $last = ""; my $quiet = 0;
    sub out { print @_ or exit 0; }
    while (1) {
      my $s = -s $f;
      if (!defined $s) { out("G\n"); exit 0; }
      if ($s < $o) { out("S $s\n"); exit 0; }
      if ($s > $o && open(my $h, "<:raw", $f)) {
        seek($h, $o, 0); my $n = $s - $o; $n = 4194304 if $n > 4194304; read($h, my $b, $n);
        my $i = rindex($b, "\n");
        while ($i < 0 && $o + length($b) < $s) { my $m = read($h, my $c, 1048576); last unless $m; $b .= $c; $i = rindex($b, "\n"); }
        close($h);
        if ($i >= 0) { $b = substr($b, 0, $i + 1); out("T $o " . length($b) . " $s\n", $b); $o += length($b); $quiet = 0; }
      }
      my $p = $last;
      eval { local $SIG{ALRM} = sub { die "slow\n" }; alarm 5; $p = qx{$cmd}; alarm 0; };
      if ($p ne $last) { $last = $p; out("P " . length($p) . "\n", $p); $quiet = 0; }
      if (++$quiet >= 5) { out("H\n"); $quiet = 0; }
      select(undef, undef, undef, 1);
    }
    """#

    private enum Frame {
        case transcript(offset: UInt64, data: Data)
        case screen(String)
        case shrank
        case gone
        case heartbeat
    }

    /// Follows the transcript and screen over one long-lived command until it ends: the
    /// connection dropped, the file shrank or moved, or the view went.
    private func stream(_ path: String) async {
        var received = false
        do {
            let command = "exec perl -e \(shellQuoted(Self.followScript)) \(shellQuoted(path)) \(offset) "
                + shellQuoted(tmux.capturePane(styled: true, last: Limits.screenLinesRead))
            let output = try await ConnectionPool.shared.follow(command, on: host)
            Logger.conversation.notice("\(self.session.id, privacy: .public): streaming from \(self.offset)")
            var buffer: [UInt8] = []
            loop: for try await chunk in output {
                guard case .stdout(let bytes) = chunk else { continue }
                buffer += bytes.readableBytesView
                while let frame = Self.nextFrame(in: &buffer) {
                    received = true
                    streamFailures = 0
                    switch frame {
                    case .transcript(let at, let data):
                        // Lines from where the reading stands, or the stream is behind: start over.
                        guard at == offset, self.path == path else { break loop }
                        offset += UInt64(data.count)
                        await arrive(data)
                        update(\.loading, to: false)
                        update(\.error, to: nil)
                        updateBlocked()
                    case .screen(let text):
                        await show(screen: text)
                        updateBlocked()
                    case .shrank:
                        Logger.conversation.notice("\(self.session.id, privacy: .public): transcript shrank while streaming")
                        reset()
                        break loop
                    case .gone:
                        lastLocate = .distantPast
                        break loop
                    case .heartbeat:
                        break
                    }
                }
                guard await keepUp(with: path) else { break }
            }
        } catch is CancellationError {
        } catch {
            Logger.conversation.notice("\(self.session.id, privacy: .public): stream ended: \(error.localizedDescription, privacy: .public)")
        }
        if !received {
            streamFailures += 1
            lastStreamFailure = .now
        }
    }

    /// What the poll did besides reading, done while streaming: finding the transcript again,
    /// since `/clear` starts a new file, and the extras. False when the transcript moved.
    private func keepUp(with path: String) async -> Bool {
        if Date.now.timeIntervalSince(lastLocate) > Timing.relocateInterval {
            try? await locate()
            guard self.path == path else { return false }
        }
        if Date.now.timeIntervalSince(lastUsageRead) > Timing.usageInterval {
            lastUsageRead = .now
            Task { await readUsage() }
        }
        if Date.now.timeIntervalSince(lastAccountRead) > Timing.accountInterval {
            lastAccountRead = .now
            Task { await readAccount() }
        }
        return true
    }

    /// The next whole frame at the front of `buffer`, taken off it; nil until one has fully come.
    private static func nextFrame(in buffer: inout [UInt8]) -> Frame? {
        guard let nl = buffer.firstIndex(of: 0x0A) else { return nil }
        let header = String(decoding: buffer[..<nl], as: UTF8.self).split(separator: " ")
        let bodyStart = nl + 1
        func body(_ length: Int) -> Data? {
            guard buffer.count - bodyStart >= length else { return nil }
            let data = Data(buffer[bodyStart..<(bodyStart + length)])
            buffer.removeSubrange(..<(bodyStart + length))
            return data
        }
        switch header.first {
        case "T":
            guard header.count >= 3, let at = UInt64(header[1]), let count = Int(header[2]) else { break }
            guard let data = body(count) else { return nil }
            return .transcript(offset: at, data: data)
        case "P":
            guard header.count >= 2, let count = Int(header[1]) else { break }
            guard let data = body(count) else { return nil }
            return .screen(String(decoding: data, as: UTF8.self))
        case "S":
            buffer.removeSubrange(...nl)
            return .shrank
        case "G":
            buffer.removeSubrange(...nl)
            return .gone
        default:
            break
        }
        // A heartbeat, or a line it doesn't know: skipped.
        buffer.removeSubrange(...nl)
        return .heartbeat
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
        offset = 0; items = []; toolIndex = [:]; tookPendingPlace = []; unmatchedResults = [:]
        blocks = []; blockStarts = []; dirtyFrom = nil; sentImagePaths = []; blocksVersion += 1
        historyStart = 0; hasEarlier = false
        reader = TranscriptReader(source: source)
        generation += 1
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
        await arrive(lines)
    }

    /// The first read: the transcript's recent end in one round trip.
    private func readFirst(from path: String) async throws {
        guard let (start, count, data) = try await TranscriptFile.recentEnd(of: path, window: initialWindow, on: host),
              offset == 0 else { return }
        historyStart = start
        offset = start + count
        hasEarlier = historyStart > 0
        guard let events = await parse(data) else { return }
        apply(events)
    }

    #if DEBUG
    fileprivate func loadDemoContent(_ data: Data, screen lines: [String]) {
        // At once, on the main actor, so the demo opens with its conversation in place.
        apply(TranscriptRecorder.events(of: data, with: source.makeParser()))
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
    private func arrive(_ data: Data) async {
        guard let events = await parse(data) else { return }
        withAnimation(Motion.quick) { apply(events) }
    }

    /// Parses new lines off the main actor with the live parser. Nil when the transcript
    /// started over meanwhile, so lines of the old one don't land in the new.
    private func parse(_ data: Data) async -> [TranscriptEvent]? {
        let started = generation
        let events = await reader.parse(data)
        return started == generation ? events : nil
    }

    private func apply(_ events: [TranscriptEvent]) {
        replay(events)
        regroup()
    }

    /// Images with their stand-ins pointed at this transcript, where their bytes stay.
    private func located(_ images: [Data]) -> [Data] {
        guard let path, !images.isEmpty else { return images }
        return TranscriptImage.located(images, in: path)
    }

    /// Plays what the parser read into the conversation, in order.
    private func replay(_ events: [TranscriptEvent]) {
        for event in events {
            switch event {
            case .lineDate(let date): lineDate(date)
            case .title(let t): title(t)
            case .user(let text, let images, let id): user(text, images: located(images), id: id)
            case .imageSource(let path): imageSource(path)
            case .assistant(let text, let id): assistant(text, id: id)
            case .tool(let call, let id): tool(call, id: id)
            case .toolResult(let toolID, let text, let isError): toolResult(of: toolID, text: text, isError: isError)
            case .toolImages(let toolID, let images): toolImages(of: toolID, located(images))
            case .event(let text, let id): self.event(text, id: id)
            case .summary(let text, let id): summary(text, id: id)
            case .skill(let name, let body, let id): skill(name, body, id: id)
            case .report(let text, let id): report(text, id: id)
            case .plan(let todos): plan(todos)
            case .workingDirectory(let path): workingDirectory(path)
            case .backgroundTask(let id, let update): backgroundTask(id, update)
            case .settings(let model, let effort, let permissions): settings(model: model, effort: effort, permissions: permissions)
            }
        }
    }

    // MARK: - Blocks

    private func markChanged(_ index: Int) {
        dirtyFrom = min(dirtyFrom ?? index, index)
    }

    /// Regroups the items from the block holding the first changed one: an arrival usually
    /// touches only the last block, a tool result the block of its call.
    private func regroup() {
        guard let from = dirtyFrom else { return }
        dirtyFrom = nil
        let k = blockStarts.lastIndex { $0 <= from } ?? 0
        let start = k < blockStarts.count ? blockStarts[k] : 0
        let grouped = ChatBlock.group(items[min(start, items.count)...])
        blocks.replaceSubrange(min(k, blocks.count)..., with: grouped.map(\.block))
        blockStarts.replaceSubrange(min(k, blockStarts.count)..., with: grouped.map(\.start))
        for (block, _) in grouped {
            if case .user(let text, _) = block.content { sentImagePaths.formUnion(MediaItem.paths(in: text)) }
        }
        blocksVersion += 1
    }

    /// The first block that arrived after `readTo`, and how many messages came from there on.
    /// Kept until the blocks or the read mark change, since the view asks for it for every row.
    func unread(after readTo: Double) -> (id: String, count: Int)? {
        let blocks = self.blocks
        if let cached = unreadCache, cached.readTo == readTo, cached.version == blocksVersion { return cached.value }
        var value: (id: String, count: Int)?
        // A second's grace: tmux keeps activity in whole seconds.
        if let first = blocks.firstIndex(where: { ($0.date?.timeIntervalSince1970 ?? 0) > readTo + 1 }) {
            value = (blocks[first].id, max(blocks[first...].filter(\.isMessage).count, 1))
        }
        unreadCache = (readTo, blocksVersion, value)
        return value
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
        let started = generation
        let events = await reader.parseHistory(data)
        guard started == generation, historyStart == end, self.path == path else { return }
        let recent = items, keptTitle = title
        items = []; toolIndex = [:]
        readingHistory = true
        replay(events)
        readingHistory = false
        items += recent
        if let keptTitle { title = keptTitle }
        toolIndex = Dictionary(items.enumerated().compactMap { i, item in
            if case .tool(let t) = item.kind { (t.id, i) } else { nil }
        }, uniquingKeysWith: { _, b in b })
        blocks = []; blockStarts = []
        markChanged(0)
        regroup()
        historyStart = newStart
        hasEarlier = newStart > 0
    }

    // MARK: - What the transcript holds

    func title(_ title: String) { self.title = title }

    func lineDate(_ date: Date?) { readingDate = date }

    private func append(_ kind: ChatItem.Kind, id: String) {
        markChanged(items.count)
        items.append(ChatItem(id: id, kind: kind, date: readingDate))
    }

    func user(_ text: String, images: [Data], id: String) {
        // With nothing pending there's nothing to settle, and normalizing the text costs two regexes.
        let arrival = !readingHistory && (!text.isEmpty || !images.isEmpty) && !pending.isEmpty
        if arrival, settles(text, images: images.count) { tookPendingPlace.insert(id) }
        append(.user(text, images: images), id: id)
        if arrival { settlePending(with: text, images: images.count) }
    }

    func imageSource(_ path: String) {
        guard !readingHistory, !path.isEmpty else { return }
        pending.removeAll { $0.text.contains(path) }
    }

    func assistant(_ text: String, id: String) { append(.assistant(text), id: id) }

    /// A call, with its result when that was read first.
    func tool(_ call: ToolCall, id: String) {
        var call = call
        if let early = unmatchedResults.removeValue(forKey: call.id) {
            if let text = early.text { attach(text, isError: early.isError, to: &call) }
            if !early.images.isEmpty { call.images = Array(early.images.prefix(Limits.imagesPerStep)) }
        }
        toolIndex[call.id] = items.count
        append(.tool(call), id: id)
    }

    private func attach(_ result: String, isError: Bool, to call: inout ToolCall) {
        call.result = String(result.prefix(Limits.toolResultCharacters))
        call.isError = isError
        call.readAnswers()
    }

    /// Joins a result to its call, or keeps it for the call when that isn't read yet. A message
    /// sent while the agent asked a question arrives as that question's result, so it settles
    /// the pending copy.
    func toolResult(of toolID: String, text: String, isError: Bool) {
        guard let index = toolIndex[toolID], index < items.count, case .tool(var call) = items[index].kind else {
            unmatchedResults[toolID, default: UnmatchedResult()].text = text
            unmatchedResults[toolID]?.isError = isError
            return
        }
        attach(text, isError: isError, to: &call)
        markChanged(index)
        items[index].kind = .tool(call)
        if !readingHistory, !text.isEmpty, call.category == .question { settlePending(with: text, images: 0) }
    }

    func toolImages(of toolID: String, _ images: [Data]) {
        guard !images.isEmpty else { return }
        guard let index = toolIndex[toolID], index < items.count, case .tool(var call) = items[index].kind else {
            unmatchedResults[toolID, default: UnmatchedResult()].images = images
            return
        }
        call.images = Array(images.prefix(Limits.imagesPerStep))
        markChanged(index)
        items[index].kind = .tool(call)
    }

    func event(_ text: String, id: String) { append(.event(text), id: id) }
    func summary(_ text: String, id: String) { append(.summary(text), id: id) }
    func skill(_ name: String, _ body: String, id: String) { append(.skill(name, body), id: id) }
    func report(_ text: String, id: String) { append(.report(text), id: id) }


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
    private static let pastedTag = NSRegularExpression.fixed(#"</?pasted_content[^>]*>"#)
    private static let uploadedImage = NSRegularExpression.fixed(#"\S*/\.cache/swarm/image-\S+"#)

    private static func normalized(_ s: String) -> String {
        uploadedImage.replacing(in: pastedTag.replacing(in: s, with: " "), with: " ")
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
        await show(screen: out)
    }

    /// Takes in a capture of the screen, from a read or the stream.
    private func show(screen out: String) async {
        // Read off the main actor: dozens of lines through the plugin's patterns on every poll.
        let agent = self.agent
        let (newSuggestion, screen, tail) = await Task.detached(priority: .userInitiated) {
            let styled = out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let lines = styled.map(ScreenText.plain)
            let tail = Array(lines.map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.unicodeScalars.allSatisfy { "─━│┃╭╮╰╯ ".unicodeScalars.contains($0) } }
                .suffix(Limits.screenTailLines))
            return (agent.suggestion(styled: styled), agent.read(screen: lines), tail)
        }.value
        if newSuggestion != suggestion { suggestion = newSuggestion }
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
            if let data = try? JSONSerialization.data(withJSONObject: json) { Task { await arrive(data) } }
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

import SwiftUI
import Observation

@MainActor
@Observable
final class AppModel {
    private enum Timing {
        /// How long launch waits for the first scan before picking a session: 80 checks 250ms apart, 20s.
        static let firstScanChecks = 80
        static let firstScanCheckInterval: Duration = .milliseconds(250)
        /// How long tmux takes to list a new session.
        static let newSessionListDelay: Duration = .milliseconds(700)
    }

    let hosts = HostStore()
    let prefs = Preferences()
    let keys = KeyStore()
    let terminals = TerminalRegistry()
    let sessions: SessionStore
    let pins = PinStore()
    let access: DeviceAccess

    /// Hosts that refused this device's key on their last scan.
    var refusedHosts: [String] {
        hosts.hosts.map(\.name).filter { sessions.hostState[$0] == .failed(SwarmError.authFailed("").shortLabel) }
    }

    /// The panes on screen, saved as they change.
    var layout = PaneLayout() {
        didSet {
            guard layout != oldValue else { return }
            layout.save()
            if let id = layout.focusedSession, id != oldValue.focusedSession { opened(id) }
            #if os(iOS)
            if layout.focusedSession != oldValue.focusedSession { reportFocus() }
            #endif
        }
    }

    /// The focused pane's TmuxSession id; a new session shares it once tmux lists it. Picking a
    /// session another pane shows focuses that pane.
    var selectedID: String? {
        get { layout.focusedSession }
        set {
            var next = layout
            next.focusedSession = newValue
            if next != layout { layout = next }
            if let newValue { UserDefaults.standard.set(newValue, forKey: DefaultsKey.lastSession) }
        }
    }

    /// The window is wide enough for panes; a phone or a narrow iPad window shows only the focused one.
    var panesFit = true

    /// The sessions you can see: every pane's, or only the focused one's when the panes don't fit.
    var sessionsOnScreen: [String] {
        panesFit ? layout.sessions : selectedID.map { [$0] } ?? []
    }
    var canSplit: Bool { panesFit && layout.canSplit && selectedID != nil }

    /// Splits the focused pane, the new pane right of or below it, showing `session` or waiting for one.
    func split(_ orientation: PaneLayout.Orientation, showing session: String? = nil) {
        guard canSplit else { return }
        layout.split(layout.focused, orientation, showing: session)
        isSessionDrawerOpen = false
    }

    /// A session dropped on a pane: at an edge it opens in a new pane on that side, in the middle it
    /// takes the pane's place.
    func drop(_ session: String, on pane: UUID, at edge: Edge?) {
        if let edge {
            guard panesFit, layout.canSplit(showing: session) else { return }
            let orientation: PaneLayout.Orientation = edge == .leading || edge == .trailing ? .sideBySide : .stacked
            layout.split(pane, orientation, showing: session, before: edge == .leading || edge == .top)
        } else {
            layout.show(session, in: pane)
        }
        UserDefaults.standard.set(session, forKey: DefaultsKey.lastSession)
        isSessionDrawerOpen = false
    }

    /// Closes a pane, the focused one by default. The session keeps running.
    func closePane(_ pane: UUID? = nil) {
        layout.close(pane ?? layout.focused)
    }
    @ObservationIgnored private var restoredSelection = false

    /// When the app last came to the front, and whether a session opened elsewhere is being shown,
    /// for `followOpenSession`.
    @ObservationIgnored var activeSince = Date.distantPast
    @ObservationIgnored var followingOpen = false

    /// True until launch picks a session, so the detail stays blank instead of flashing "Pick a session".
    var isRestoringSelection = true

    /// Reopens the last session if it still runs, otherwise the most recently active one.
    /// Runs once at launch and never overrides a session already picked.
    func restoreSelection() async {
        guard !restoredSelection else { return }
        restoredSelection = true
        defer { isRestoringSelection = false }
        #if DEBUG
        if DebugFlag.open.isSet || DebugFlag.noRestore.isSet || DebugFlag.screen.isSet || DebugFlag.newSession.isSet { return }
        #endif
        if selectedID == nil, var saved = PaneLayout.saved(), saved.isSplit {
            saved.closePanes(where: AppShell.isShell)
            if saved.isSplit {
                if !saved.sessions.allSatisfy({ id in sessions.sessions.contains { $0.id == id } }) {
                    for _ in 0..<Timing.firstScanChecks where !sessions.hasScanned { try? await Task.sleep(for: Timing.firstScanCheckInterval) }
                }
                guard selectedID == nil else { return }
                layout = saved
                isSessionDrawerOpen = false
                return
            }
        }
        let last = UserDefaults.standard.string(forKey: DefaultsKey.lastSession)
        if selectedID == nil, let last, sessions.sessions.contains(where: { $0.id == last }) {
            selectedID = last
            isSessionDrawerOpen = false
            return
        }
        for _ in 0..<Timing.firstScanChecks where !sessions.hasScanned { try? await Task.sleep(for: Timing.firstScanCheckInterval) }
        guard selectedID == nil, !sessions.sessions.isEmpty else { return }
        if let last, sessions.sessions.contains(where: { $0.id == last }) {
            selectedID = last
        } else {
            selectedID = sessions.sessions.max { $0.activity < $1.activity }?.id
        }
        isSessionDrawerOpen = false
    }
    /// The session list is slid out over the session at phone width.
    var isSessionDrawerOpen = false
    let files = FilePanels()
    /// Agents' conversations, kept while the app runs so switching back is instant.
    private var conversations: [String: Conversation] = [:]

    /// Creates a session's terminal and conversation before the view draws them, since
    /// creating observed objects during a SwiftUI update is a mutation mid-update.
    func prepareWorkspace(_ id: String) {
        _ = terminal(for: id)
        if let s = session(id: id), let host = hosts.host(named: s.host) { _ = conversation(for: s, host: host) }
    }

    /// The conversation `prepareWorkspace` made, if it's still the same tmux session and agent.
    func existingConversation(for session: TmuxSession) -> Conversation? {
        existingConversation(id: session.id, identity: SessionStore.Identity(session))
    }

    /// The same, by the session's identity alone, for views that shouldn't redraw on every scan.
    func existingConversation(id: String, identity: SessionStore.Identity?) -> Conversation? {
        guard let identity, let kept = conversations[id], kept.agent.kind == identity.agent,
              abs(kept.session.created.timeIntervalSince(identity.created)) < Self.sameSessionTolerance else { return nil }
        return kept
    }

    /// How far apart two creation times can be and still be the same tmux session.
    private static let sameSessionTolerance: TimeInterval = 2

    /// The session's agent conversation, kept only while it's the same tmux session by creation time.
    func conversation(for session: TmuxSession, host: Host) -> Conversation? {
        if let kept = conversations[session.id], kept.agent.kind == session.agent?.kind,
           abs(kept.session.created.timeIntervalSince(session.created)) < Self.sameSessionTolerance { return kept }
        conversations[session.id]?.end()
        guard let made = Conversation(host: host, session: session) else { return nil }
        #if DEBUG
        if DemoMode.isOn { made.loadDemo(transcript: DemoMode.transcript(for: session), screen: DemoMode.screen(for: session)) }
        #endif
        conversations[session.id] = made
        return made
    }
    enum WorkspaceMode { case conversation, terminal }
    /// Modes picked by hand; until then agent sessions show the conversation, the rest the terminal.
    var chosenModes: [String: WorkspaceMode] = [:]

    func mode(for id: String) -> WorkspaceMode {
        chosenModes[id] ?? (sessions.identity(of: id)?.hasConversation == true ? .conversation : .terminal)
    }

    /// Switches between the conversation and the terminal.
    func toggleMode(for id: String) {
        guard sessions.identity(of: id)?.hasConversation == true else { return }
        withAnimation(Motion.gentle) { chosenModes[id] = mode(for: id) == .conversation ? .terminal : .conversation }
    }

    var columns: NavigationSplitViewVisibility = .all
    var showNewSession = false
    /// Bumped to open the find bar in the conversation on screen.
    var findInConversation = 0
    /// Where the next New Session starts, when opened from a folder.
    var newSessionPreset: NewSessionPreset?
    var showSettings = false
    var showPinned = false
    var showCommands = false
    /// The session ⌘W asks to end.
    var confirmEnd: TmuxSession?

    /// Simulator test launches skip the notification prompt, which would keep the app inactive so it never scans.
    init() {
        let prefs = self.prefs
        sessions = SessionStore(hosts: hosts, interval: { prefs.refreshInterval })
        access = DeviceAccess(hosts: hosts, keys: keys)
        let keys = self.keys
        Task { await ConnectionPool.shared.configure { await keys.credential() } }
        terminals.showKeyBar = prefs.showKeyBar
        let hosts = self.hosts
        files.restore { hosts.host(named: $0) }
        #if DEBUG && targetEnvironment(simulator)
        let testLaunch = DebugFlag.anySet
        if testLaunch { Alerts.shared.disabled = true } else { Alerts.shared.start() }
        #else
        Alerts.shared.start()
        #endif
        sessions.marks.openedElsewhere = { [weak self] in self?.followOpenSession() }
        sessions.onCommand = { [weak self] in self?.run($0) }
        sessions.onNewUnderOldName = { [weak self] id in
            self?.discardState(for: id)
            NotifySettings.shared.setRule(nil, for: id)
            UserDefaults.standard.removeObject(forKey: DefaultsKey.draft(sessionID: id))
        }
        #if os(iOS)
        sessions.onPublish = { [weak self] store in
            Alerts.shared.update(store.sessions)
            LiveStatus.shared.update(store.sessions, hidden: store.hidden,
                                     unread: Set(store.sessions.filter { store.isUnread($0) }.map(\.id)))
            // The selected session may come in with a later scan than the selection.
            self?.reportFocus()
        }
        #else
        sessions.onPublish = { store in Alerts.shared.update(store.sessions) }
        #endif
        Alerts.shared.visible = { [weak self] in self?.isActive == true ? Set(self?.sessionsOnScreen ?? []) : [] }
        Alerts.shared.open = { [weak self] id in
            self?.selectedID = id
            self?.isSessionDrawerOpen = false
        }
        CommandKeyHoldMonitor.shared.onChange = { [weak self] held in
            withAnimation(Motion.quick) { self?.commandHeld = held }
        }
        #if DEBUG
        if DemoMode.isOn { DemoMode.apply(to: self) }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        DebugLaunch.apply(to: self)
        #endif
        #if DEBUG && os(macOS)
        DebugLaunch.apply(to: self)
        #endif
    }

    func session(id: String) -> TmuxSession? { sessions.session(id: id) }

    /// The live terminal for an id, opening one if needed.
    func terminal(for id: String) -> TerminalSession? {
        if let open = terminals.existing(id) { return open }
        guard let tmuxSession = session(id: id), let host = hosts.host(named: tmuxSession.host) else { return nil }
        return terminals.terminal(for: tmuxSession, host: host, fontSize: prefs.fontSize)
    }

    /// Starts or attaches a tmux session, running `agent` in it if given, and making the folder first with `createFolder`.
    /// `origin` is the session it was started from, whose group it joins.
    func startSession(name: String, directory: String?, agent: (any AgentPlugin)? = nil, createFolder: Bool = false,
                      from origin: String? = nil, host: Host) {
        let clean = SessionStore.sanitize(name)
        guard !clean.isEmpty else { return }
        let existing = sessions.sessions.contains { $0.host == host.name && $0.socket == nil && $0.name == clean }
        if !existing { discardState(for: TmuxSession.id(host: host.name, socket: nil, name: clean)) }
        let (_, id) = terminals.newSession(name: clean, directory: directory, run: agent?.command,
                                           createFolder: createFolder && !existing,
                                           host: host, fontSize: prefs.fontSize)
        if let origin, origin != id { sessions.startedFrom[id] = origin }
        selectedID = id
        Task {
            try? await Task.sleep(for: Timing.newSessionListDelay)
            await sessions.refresh()
        }
    }

    /// Shells outside tmux, oldest first. Not saved: they end with the app.
    private(set) var shells: [AppShell] = []

    func shell(id: String) -> AppShell? { shells.first { $0.id == id } }

    /// Opens a login shell outside tmux and selects it.
    func startShell(name: String, directory: String?, createFolder: Bool = false, host: Host) {
        let folder = directory?.trimmingCharacters(in: .whitespaces) ?? ""
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let shell = AppShell(host: host.name, name: trimmed.isEmpty ? "shell" : trimmed, folder: folder)
        shells.append(shell)
        _ = terminals.newShell(shell, createFolder: createFolder, host: host, fontSize: prefs.fontSize)
        selectedID = shell.id
        isSessionDrawerOpen = false
    }

    /// Ends the shell: its terminal closes, and with it the SSH channel and the shell.
    func closeShell(_ id: String) {
        terminals.close(id)
        discardState(for: id)
        shells.removeAll { $0.id == id }
        layout.remove(session: id)
    }

    func endSession(_ s: TmuxSession) {
        terminals.close(s.id)
        discardState(for: s.id)
        layout.remove(session: s.id)
        Task { try? await sessions.kill(s) }
    }

    /// Drops everything kept for a session, so a new one by the same name starts clean.
    func discardState(for id: String) {
        conversations[id]?.end()
        conversations[id] = nil
        files.discardState(for: id)
        chosenModes[id] = nil
        screenInPanel[id] = nil
    }

    func rename(_ s: TmuxSession, to name: String) {
        Task {
            try? await sessions.rename(s, to: name)
            let newID = TmuxSession.id(host: s.host, socket: s.socket, name: SessionStore.sanitize(name))
            if layout.pane(showing: s.id) != nil, sessions.sessions.contains(where: { $0.id == newID }) {
                terminals.close(s.id)
                layout.rename(session: s.id, to: newID)
            }
        }
    }

    var showHidden: Bool {
        get { sessions.showHidden }
        set { sessions.showHidden = newValue }
    }

    /// The sessions as the sidebar lists them, for shortcuts and swiping between sessions.
    var visibleSessions: [TmuxSession] {
        sessions.sidebar.order.compactMap { sessions.session(id: $0) }
    }

    /// ⌘ is held alone, so the list shows each row's shortcut.
    var commandHeld = false
    var showShortcuts = false
    var fullImage: RemoteDocument?
    /// The host whose screen is open full screen on iOS.
    var screenHost: Host?
    /// Sessions whose side panel shows their host's screen.
    var screenInPanel: [String: Host] = [:]

    /// The selected session when its side panel shows files or a screen.
    var sessionWithPanel: String? {
        selectedID.flatMap { files.isOpen($0) || screenInPanel[$0] != nil ? $0 : nil }
    }

    let screens = ScreenRegistry()

    /// Selects the session `offset` rows away, wrapping around, skipping those other panes show.
    func selectSession(offset: Int) {
        let elsewhere = Set(layout.sessions).subtracting([selectedID].compactMap { $0 })
        let list = visibleSessions.filter { !elsewhere.contains($0.id) }
        guard !list.isEmpty else { return }
        let current = selectedID.flatMap { id in list.firstIndex { $0.id == id } } ?? (offset > 0 ? -1 : 0)
        selectedID = list[(current + offset + list.count) % list.count].id
        isSessionDrawerOpen = false
    }

    func selectSession(at index: Int) {
        let list = visibleSessions
        guard list.indices.contains(index) else { return }
        selectedID = list[index].id
        isSessionDrawerOpen = false
    }

    @ObservationIgnored var isActive = true
    #if os(iOS)
    @ObservationIgnored var backgroundTime: UIBackgroundTaskIdentifier = .invalid
    #endif
    /// The layout before going to the background, restored on return: the app switcher's
    /// snapshots redraw the window at other sizes and the split view keeps its sidebar hidden after.
    @ObservationIgnored var layoutBeforeLeaving: (columns: NavigationSplitViewVisibility, isSessionDrawerOpen: Bool)?
}

/// A machine and folder to start a new session in.
struct NewSessionPreset: Equatable {
    let host: String
    let folder: String
}

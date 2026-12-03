import SwiftUI
import PhotosUI

/// A session's toolbar: the list toggle, the conversation or terminal switch, Files, Screen and the ••• menu.
struct WorkspaceToolbar: ToolbarContent {
    typealias Mode = AppModel.WorkspaceMode

    let id: String
    let terminal: TerminalSession
    let isToolbarCrowded: Bool
    /// Only the ••• menu, which then holds the sessions and mode buttons too.
    var isMinimal = false
    let transcriptBlocked: Bool
    @Binding var photos: [PhotosPickerItem]
    @Binding var uploading: Bool
    @Binding var newTerminalName: String?
    @Environment(AppModel.self) private var model
    @Environment(\.listFillsWindow) private var listFillsWindow
    @Environment(\.isRegularWidth) private var isRegularWidth
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    private var session: TmuxSession? { model.session(id: id) }
    private var hasConversation: Bool { session?.hasConversation == true }
    private var mode: Mode { model.mode(for: id) }
    private var panelOpen: Bool {
        model.files.isOpen(id)
    }

    var body: some ToolbarContent {
        #if os(iOS)
        if !isMinimal {
            ToolbarItem(placement: .navigation) {
                Button {
                    Keyboard.dismiss()
                    toggleSessions()
                } label: {
                    Image(systemName: "sidebar.leading")
                }
                .accessibilityLabel(sessionsTitle)
                .keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
        #endif
        if !isMinimal, hasConversation, let agent = session?.agent {
            ToolbarItem(placement: .primaryAction) {
                Button { Keyboard.dismiss(); model.toggleMode(for: id) } label: {
                    Group {
                        if mode == .conversation {
                            Image(systemName: "apple.terminal")
                        } else {
                            agent.mark.image(size: 19)
                        }
                    }
                    .transition(.opacity)
                    .contentShape(Rectangle())
                        .overlay(alignment: .topTrailing) {
                            if mode == .conversation, transcriptBlocked {
                                Circle().fill(Theme.attention)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 3, y: -2)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .animation(Motion.quick, value: transcriptBlocked)
                }
                .accessibilityLabel(mode == .conversation ? "Show Terminal" : "Show Conversation")
            }
            .toolbarPriority(high: true)
        }

        if !isToolbarCrowded || panelOpen {
            ToolbarItem(placement: .primaryAction) {
                Button { Keyboard.dismiss(); toggleFiles(terminal) } label: {
                    Image(systemName: panelOpen ? "folder.fill" : "folder")
                        .contentTransition(.symbolEffect(.replace))
                }
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityLabel(filesTitle)
            }
            .toolbarPriority(high: false)
        }

        if !isToolbarCrowded {

            ToolbarItem(placement: .primaryAction) {
                Button { Keyboard.dismiss(); showScreen(terminal.host) } label: {
                    Image(systemName: "display").symbolRenderingMode(.monochrome)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .accessibilityLabel("Screen")
            }
            .toolbarPriority(high: false)
        }

        if !isMinimal {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }

        ToolbarItem(placement: .primaryAction) {
            Menu {
                #if os(iOS)
                if isMinimal {
                    Button(sessionsTitle, systemImage: "sidebar.leading") { Keyboard.dismiss(); toggleSessions() }
                    if hasConversation {
                        Button(mode == .conversation ? "Show Terminal" : "Show Conversation",
                               systemImage: mode == .conversation ? "apple.terminal" : "bubble.left") { Keyboard.dismiss(); model.toggleMode(for: id) }
                    }
                    Divider()
                }
                #endif
                if isToolbarCrowded {
                    if !panelOpen {
                        Button(filesTitle, systemImage: "folder") { toggleFiles(terminal) }
                    }
                    Button("Screen", systemImage: "display") { showScreen(terminal.host) }
                    Divider()
                }
                if mode == .terminal {
                    PhotosPicker(selection: $photos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images) {
                        Label("Attach Images", systemImage: "photo.badge.plus")
                    }
                    Divider()
                }
                if session?.hasConversation == true {
                    Button("Find", systemImage: "magnifyingglass") { model.findInConversation += 1 }
                }
                Button("New Terminal Here", systemImage: "apple.terminal") {
                    newTerminalName = freeName("\(terminal.sessionName)-terminal", on: terminal.host)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                if model.panesFit {
                    Divider()
                    Button("Split Right", systemImage: "rectangle.split.2x1") { withAnimation(Motion.gentle) { model.split(.sideBySide) } }
                        .disabled(!model.canSplit)
                    Button("Split Down", systemImage: "rectangle.split.1x2") { withAnimation(Motion.gentle) { model.split(.stacked) } }
                        .disabled(!model.canSplit)
                    if model.layout.isSplit {
                        Button("Close Pane", systemImage: "xmark.rectangle") { withAnimation(Motion.gentle) { model.closePane() } }
                    }
                }
                if terminal.isShell {
                    Divider()
                    Button("Close Shell", systemImage: "xmark") { model.closeShell(id) }
                } else {
                    Button("Reconnect", systemImage: "arrow.clockwise") { terminal.reconnect() }
                    Divider()
                    Button("Close", systemImage: "rectangle.portrait.and.arrow.right") {
                        model.terminals.close(id)
                        model.selectedID = nil
                    }
                }
                if let session {
                    Button("End Session", systemImage: "xmark", role: .destructive) { model.endSession(session) }
                        .tint(Theme.destructive)
                }
                #if os(iOS)
                Divider()
                Button("Settings", systemImage: "gearshape") { model.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
                #endif
            } label: {
                Group {
                    if uploading { Loading(size: .small) } else { Image(systemName: "ellipsis") }
                }
                .transition(.opacity)
                .animation(Motion.quick, value: uploading)
            }
            .accessibilityLabel("Session")
            .menuIndicator(.hidden)
            .simultaneousGesture(TapGesture().onEnded { if !isMinimal { Keyboard.dismiss() } })
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                photos = []
                Task { for item in items { await attach(item, to: terminal) } }
            }
        }
        .toolbarPriority(high: true)
    }

    #if os(iOS)
    private var sessionsTitle: String { listFillsWindow ? "Sessions" : "Toggle Sidebar" }

    private func toggleSessions() {
        withAnimation(Motion.gentle) {
            if listFillsWindow {
                model.isSessionDrawerOpen = true
            } else {
                model.columns = model.columns == .detailOnly ? .all : .detailOnly
            }
        }
    }
    #endif

    private var filesTitle: String {
        panelOpen ? "Close Files" : "Open Files"
    }

    private func toggleFiles(_ terminal: TerminalSession) {
        if model.screenInPanel[id] != nil {
            withAnimation(Motion.gentle) { model.screenInPanel[id] = nil }
            if !panelOpen { Task { await openFiles(terminal) } }
        } else if panelOpen {
            withAnimation(Motion.gentle) { model.files.closeFilesPanel(for: id) }
        } else {
            Task { await openFiles(terminal) }
        }
    }

    private func attach(_ item: PhotosPickerItem, to terminal: TerminalSession) async {
        uploading = true
        defer { uploading = false }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        if let path = try? await RemoteFiles.upload(data, ext: ext, on: terminal.host) {
            terminal.send(" " + path + " ")
            _ = terminal.view.becomeFirstResponder()
        }
    }

    private func showScreen(_ host: Host) {
        #if os(macOS)
        openWindow(id: "screen", value: host.name)
        #else
        _ = model.terminals.existing(id)?.view.resignFirstResponder()
        if isRegularWidth {
            withAnimation(Motion.gentle) {
                model.screenInPanel[id] = model.screenInPanel[id] == nil ? host : nil
            }
        } else {
            model.screenHost = host
        }
        #endif
    }

    /// `base`, or base-2, base-3 and so on when a session on the host already has it.
    private func freeName(_ base: String, on host: Host) -> String {
        let clean = SessionStore.sanitize(base)
        let taken = Set(model.sessions.sessions.filter { $0.host == host.name && $0.socket == nil }.map(\.name))
        var name = clean
        var n = 2
        while taken.contains(name) { name = "\(clean)-\(n)"; n += 1 }
        return name
    }

    private func openFiles(_ terminal: TerminalSession) async {
        var start = "~"
        if let s = model.session(id: id) {
            start = await RemoteFiles.currentDirectory(of: s, on: terminal.host)
        } else if let shell = model.shell(id: id), !shell.folder.isEmpty {
            start = shell.folder
        }
        model.files.browseFiles(for: id, from: start)
    }
}

private extension ToolbarContent {
    /// Which items stay on a short toolbar and which fold into its overflow first (iOS 27 and later).
    @ToolbarContentBuilder
    func toolbarPriority(high: Bool) -> some ToolbarContent {
        if #available(iOS 27, macOS 27, *) {
            visibilityPriority(high ? .high : .low)
        } else {
            self
        }
    }
}

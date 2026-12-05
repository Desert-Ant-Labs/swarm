import SwiftUI

/// The whole window on every platform: the session list, the session and its side panel.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    #endif
    @Environment(\.isRegularWidth) private var isRegularWidth

    var body: some View {
        Group {
            if !isRegularWidth {
                CompactRoot { sessionStack }
            } else {
                SplitRoot(session: { sessionStack }, panel: panel)
            }
        }
        .environment(\.listFillsWindow, !isRegularWidth)
        .onChange(of: isRegularWidth, initial: true) { model.panesFit = $1 }
        #if DEBUG
        .overlay {
            if DebugFlag.showLoader.isSet {
                Theme.canvas.ignoresSafeArea().overlay { Loading(size: .large) }
            }
        }
        #endif
        #if os(iOS)
        .ignoresSafeArea(.keyboard)
        #endif
        .canvasBackground()
        .sheet(isPresented: Bindable(model).showNewSession) { NewSessionView().leadingSheet() }
        .deviceRequests(model.access)
        .confirmationDialog(model.confirmEnd.map { "End \($0.name)?" } ?? "",
                            isPresented: Binding(presenting: Bindable(model).confirmEnd),
                            titleVisibility: .visible) {
            Button("End Session", role: .destructive) {
                if let s = model.confirmEnd { model.endSession(s) }
                model.confirmEnd = nil
            }
            .keyboardShortcut(.defaultAction)
        } message: {
            Text("Everything running in it stops.")
        }
        .sheet(isPresented: Bindable(model).showShortcuts) { ShortcutsView().leadingSheet() }
        .sheet(isPresented: Bindable(model).showCommands) { CommandPanel().leadingSheet() }
        .overlay {
            if let doc = model.fullImage {
                FullScreenImage(doc: doc) { withAnimation(Motion.gentle) { model.fullImage = nil } }
                    .transition(.opacity)
            }
        }
        #if os(iOS)
        .sheet(isPresented: Bindable(model).showSettings) { SettingsView().leadingSheet() }
        .sheet(isPresented: Bindable(model).showPinned) { PinnedView().leadingSheet() }
        #else
        .onChange(of: model.showSettings) { _, show in
            guard show else { return }
            openSettings()
            model.showSettings = false
        }
        .onChange(of: model.showPinned) { _, show in
            guard show else { return }
            openWindow(id: "pinned")
            model.showPinned = false
        }
        #endif
        #if os(macOS) && DEBUG
        .task {
            if let name = DebugFlag.screen.value {
                openWindow(id: "screen", value: name)
            }
            if DebugFlag.newSession.isSet {
                try? await Task.sleep(for: .seconds(1))
                model.showNewSession = true
            }
        }
        #endif
        #if os(iOS)
        .fullScreenCover(item: Bindable(model).screenHost) { host in
            ScreenView(host: host, presentation: .fullScreen, onClose: { model.screenHost = nil },
                       onResize: isRegularWidth ? { backToPanel(host) } : nil)
        }
        #endif
        .onChange(of: scenePhase, initial: true) { old, phase in
            if old == .active, phase != .active { model.leavingForeground() }
            switch phase {
            case .active:
                model.backInForeground()
                model.becameActive()
            case .background: model.resignedActive()
            default: break
            }
        }
    }

    /// The selected session's id when its side panel has something to show.
    private var openFiles: String? { model.sessionWithPanel }

    @ViewBuilder private func panel(_ id: String) -> some View {
        if let host = model.screenInPanel[id] {
            ScreenView(host: host, presentation: .panel,
                       onClose: { withAnimation(Motion.gentle) { model.screenInPanel[id] = nil } },
                       onResize: {
                           model.screenHost = host
                           model.screenInPanel[id] = nil
                       })
        } else {
            FileInspector(id: id)
        }
    }

    /// Moves the full-screen screen back into the selected session's side panel.
    private func backToPanel(_ host: Host) {
        if let id = model.selectedID { model.screenInPanel[id] = host }
        model.screenHost = nil
    }

    /// A fold or a resize swaps the files sheet for the side column (or back) and dismisses the old
    /// one; that dismissal moves the panel, so it only closes it when the width class hasn't changed.
    static func stillRegular(_ regular: Bool) -> Bool {
        #if os(iOS)
        LiveWidth.isRegular == regular
        #else
        true
        #endif
    }

    static func closePanel(_ id: String, in model: AppModel) {
        model.files.closeFilesPanel(for: id)
        model.screenInPanel[id] = nil
    }

    private var sessionStack: some View {
        NavigationStack {
            Group {
                if isRegularWidth, !model.isRestoringSelection || model.selectedID != nil || model.layout.isSplit {
                    PaneArea()
                } else if let id = model.selectedID {
                    WorkspaceView(id: id).id(id)
                        .workspaceTitle(id)
                        .transition(.opacity)
                } else {
                    Group {
                        if model.isRestoringSelection {
                            Theme.canvas.ignoresSafeArea()
                        } else {
                            emptyDetail
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(Motion.quick, value: model.selectedID)
        }
        .sheet(isPresented: Binding(
            get: { !isRegularWidth && openFiles != nil },
            set: { if !$0, Self.stillRegular(false), let id = model.selectedID { Self.closePanel(id, in: model) } })) {
            if let id = model.selectedID {
                panel(id)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationBackground(Theme.canvas)
            }
        }
    }

    /// Shown with no session picked, on the same canvas as the list beside it.
    private var emptyDetail: some View {
        EmptyState(title: "Pick a session", icon: { MarkTile() }) {
            EmptyStateButton(title: "New Session", symbol: "plus") { model.showNewSession = true }
        }
        .canvasBackground()
        #if os(iOS)
        .containerBackground(Theme.canvas, for: .navigation)
        #endif
        .floatingChrome()
    }
}

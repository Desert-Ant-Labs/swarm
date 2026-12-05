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
            if !isRegularWidth { CompactRoot(session: { sessionStack }) } else { splitView }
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
                            isPresented: Binding(get: { model.confirmEnd != nil }, set: { if !$0 { model.confirmEnd = nil } }),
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
    private func stillRegular(_ regular: Bool) -> Bool {
        #if os(iOS)
        LiveWidth.isRegular == regular
        #else
        true
        #endif
    }

    private func closePanel(_ id: String) {
        model.files.closeFilesPanel(for: id)
        model.screenInPanel[id] = nil
    }

    /// Sessions and session in a split view, with files or the screen beside them: in the inspector
    /// on the Mac, in a column of our own on iPhone and iPad.
    /// On the Mac both columns use fixed min and ideal widths, never content sizes, which sent AppKit into a size-constraint loop that crashed the app.
    @ViewBuilder private var splitView: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $model.columns) {
            sessionList
        } detail: {
            sessionStack
                #if os(macOS)
                .frame(minWidth: ColumnLayout.detailMinWidth, idealWidth: ColumnLayout.detailIdealWidth, maxWidth: .infinity, maxHeight: .infinity)
                #else
                // Without the sidebar button, the split view no longer brings the sidebar back on
                // a swipe from the leading edge, so the swipe is ours. On the detail column, not the
                // split view: the column's touches never reached a recognizer on the split view.
                .gesture(EdgePan(
                    changed: { _ in },
                    ended: { translation, velocity in
                        guard translation + velocity * 0.25 > ColumnLayout.drawerSessionPeek else { return }
                        sidebarTuckedAway = false
                        withAnimation(Motion.gentle) { model.columns = .all }
                    },
                    enabled: model.columns == .detailOnly))
                #endif
        }
        .navigationSplitViewStyle(.balanced)
        #if os(iOS)
        .toolbar(removing: .sidebarToggle)
        .overlay(alignment: .leading) { sidebarDragGuide }
        .withPanelColumn(inspectorShown.wrappedValue ? openFiles : nil) { id in
            let width = min(panelOpenWidth, panelWidthLimit)
            // While dragging, the panel grows over the session or uncovers it, and the session
            // takes its new width once on release: reflowing the thread with every move stuttered.
            panel(id)
                .environment(\.panelShowsClose, false)
                .frame(width: panelDragWidth ?? width)
                .background(Theme.canvas)
                .overlay(alignment: .leading) { Theme.hairline.frame(width: 1).ignoresSafeArea() }
                .overlay(alignment: .leading) {
                    ColumnResizeHandle(edge: .leading, width: panelDragWidth ?? width,
                                       dragging: { panelDragWidth = clampedPanel($0) },
                                       ended: { w in
                                           panelOpenWidth = clampedPanel(w)
                                           panelDragWidth = nil
                                       })
                }
                .frame(width: width, alignment: .trailing)
                .background(Theme.canvas.ignoresSafeArea())
        }
        #else
        .inspector(isPresented: inspectorShown) {
            if let id = openFiles ?? closingPanel {
                panel(id)
                    .frame(minWidth: ColumnLayout.panelMinWidth, idealWidth: ColumnLayout.panelIdealWidth, maxWidth: .infinity, maxHeight: .infinity)
                    .inspectorColumnWidth(min: ColumnLayout.panelMinWidth, ideal: panelOpenWidth, max: ColumnLayout.panelMaxWidth)
                    .environment(\.panelShowsClose, false)
            }
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .onChange(of: openFiles) { old, new in
            closingPanel = new == nil ? old : nil
            panelOpenWidth = PanelWidth.saved(for: new)
            #if os(macOS)
            guard old != nil, new != nil, old != new else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { panelReopening = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                withTransaction(quiet) { panelReopening = false }
            }
            #endif
        }
        .onChange(of: openFiles != nil) { _, open in
            guard isRegularWidth else { return }
            if open, model.columns != .detailOnly, windowWidth < ColumnLayout.sidebarTuckBreakpoint {
                sidebarTuckedAway = true
                withAnimation(Motion.gentle) { model.columns = .detailOnly }
            } else if !open, sidebarTuckedAway {
                sidebarTuckedAway = false
                withAnimation(Motion.gentle) { model.columns = .all }
            }
        }
        .onChange(of: model.selectedID, initial: true) { _, id in
            if id == nil { withAnimation(Motion.quick) { model.columns = .all } }
        }
    }

    @State private var windowWidth: CGFloat = 0
    /// The panel's width while its edge is dragged; the session keeps its width until release.
    @State private var panelDragWidth: CGFloat?
    private func clampedPanel(_ w: CGFloat) -> CGFloat { min(max(w, ColumnLayout.panelMinWidth), panelWidthLimit) }

    #if os(iOS)
    /// The sidebar's width while its edge is dragged, as dragged: the split view takes it on release.
    @State private var sidebarDragWidth: CGFloat?
    @AppStorage(DefaultsKey.sidebarWidth) private var sidebarWidth = Double(ColumnLayout.sidebarIdealWidth)
    /// Dragged this far past its narrowest, the sidebar hides on release.
    private static let sidebarHideReach: CGFloat = 80

    private func sidebarDragEnded(_ w: CGFloat) {
        sidebarDragWidth = nil
        if w < ColumnLayout.sidebarMinWidth - Self.sidebarHideReach {
            withAnimation(Motion.gentle) { model.columns = .detailOnly }
        } else {
            sidebarWidth = Double(min(max(w, ColumnLayout.sidebarMinWidth), ColumnLayout.sidebarMaxWidth))
        }
    }

    /// Where the sidebar's edge will land, drawn over the split view while it's dragged: moving
    /// the column itself reflowed the session with every move. Faded when letting go would hide it.
    @ViewBuilder private var sidebarDragGuide: some View {
        if let w = sidebarDragWidth {
            let hides = w < ColumnLayout.sidebarMinWidth - Self.sidebarHideReach
            let x = hides ? max(w, 0) : min(max(w, ColumnLayout.sidebarMinWidth), ColumnLayout.sidebarMaxWidth)
            Rectangle()
                .fill(Theme.accent.opacity(hides ? 0.3 : 0.8))
                .frame(width: 2)
                .ignoresSafeArea()
                .offset(x: x - 1)
                .allowsHitTesting(false)
        }
    }
    #endif

    /// The widest the panel drags to: the session keeps its least width beside it.
    private var panelWidthLimit: CGFloat {
        Swift.max(Swift.min(ColumnLayout.panelMaxWidth, windowWidth - ColumnLayout.detailMinWidth), ColumnLayout.panelMinWidth)
    }
    /// The panel just closed, still drawn while its column slides away. Dragged shut, the column
    /// otherwise lost its content mid-collapse and sometimes stopped there as an empty strip.
    @State private var closingPanel: String?
    /// The saved panel width, read only on open or session change so the column never chases its own size.
    @State private var panelOpenWidth: CGFloat = PanelWidth.saved(for: nil)
    /// Closes the panel briefly when switching sessions, since the column only takes its width as it opens.
    @State private var panelReopening = false
    /// The panel hid the sidebar to make room, so closing it brings it back.
    @State private var sidebarTuckedAway = false

    private var inspectorShown: Binding<Bool> {
        Binding(
            get: { isRegularWidth && openFiles != nil && !panelReopening },
            set: { if !$0, !panelReopening, stillRegular(true), let id = model.selectedID { closePanel(id) } })
    }

    private var sessionList: some View {
        SessionListView()
            .navigationSplitViewColumnWidth(min: ColumnLayout.sidebarMinWidth, ideal: ColumnLayout.sidebarIdealWidth, max: ColumnLayout.sidebarMaxWidth)
            #if os(iOS)
            .sidebarWidth(min: ColumnLayout.sidebarMinWidth, ideal: CGFloat(sidebarWidth), max: ColumnLayout.sidebarMaxWidth)
            .overlay(alignment: .trailing) {
                if isRegularWidth {
                    ColumnResizeHandle(edge: .trailing, width: CGFloat(sidebarWidth),
                                       dragging: { sidebarDragWidth = $0 }, ended: sidebarDragEnded)
                }
            }
            .toolbar(removing: .sidebarToggle)
            #endif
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
            set: { if !$0, stillRegular(false), let id = model.selectedID { closePanel(id) } })) {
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

#if os(iOS)
private extension View {
    /// The files or screen panel beside the split view, in place of the inspector: iOS gives the
    /// inspector no width to drag, and in a narrow window turns it into a sheet, which a fold of
    /// the Duo left behind, empty, over the session.
    func withPanelColumn<Panel: View>(_ id: String?, @ViewBuilder panel: @escaping (String) -> Panel) -> some View {
        HStack(spacing: 0) {
            self
            if let id {
                panel(id).transition(.move(edge: .trailing))
            }
        }
        .animation(Motion.gentle, value: id)
    }
}
#endif

/// The phone-width layout: the session on top of the list, which a button or a leading-edge swipe slides out.
/// The shadow sits on a plain shape behind the session, since shadowing the live view redraws it every frame.
struct CompactRoot<Session: View>: View {
    @ViewBuilder var session: () -> Session
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var drag: CGFloat = 0
    /// How far the edge swipe has pulled the session aside.
    @State private var edgeDrag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.width
            let nothingOpen = model.selectedID == nil
            let width = nothingOpen ? full : min(full - ColumnLayout.drawerSessionPeek, ColumnLayout.drawerMaxWidth)
            let open = model.isSessionDrawerOpen || nothingOpen
            let x = min(max((open ? width : 0) + drag + edgeDrag, 0), width)
            let progress = width > 0 ? x / width : 0

            ZStack(alignment: .topLeading) {
                NavigationStack { SessionListView() }
                    .frame(width: width)
                    .offset(x: reduceMotion ? 0 : (progress - 1) * 40)
                    .opacity(reduceMotion ? (progress > 0 ? 1 : 0) : 1)

                if !nothingOpen {
                    session()
                        .clipShape(.rounded(progress > 0 ? Radius.l * 2 : 0))
                        .background {
                            RoundedRectangle.rounded(Radius.l * 2)
                                .fill(Theme.canvas)
                                .shadow(color: .black.opacity(0.18 * progress), radius: 24, x: -4)
                                .opacity(progress > 0 ? 1 : 0)
                        }
                        .overlay {
                            if open {
                                Color.clear.contentShape(Rectangle())
                                    .onTapGesture { close() }
                                    .accessibilityLabel("Back to Session")
                            }
                        }
                        .offset(x: x)
                        .ignoresSafeArea()
                }
            }
            .background(Theme.sidebar.ignoresSafeArea())
            .gesture(nothingOpen || !open ? nil : DragGesture(minimumDistance: 10)
                .updating($drag) { v, state, _ in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    state = v.translation.width
                }
                .onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    let end = width + v.predictedEndTranslation.width
                    withAnimation(Motion.gentle) { model.isSessionDrawerOpen = end > width / 2 }
                })
            #if os(iOS)
            .gesture(EdgePan(
                changed: { edgeDrag = max($0, 0) },
                ended: { translation, velocity in
                    let end = translation + velocity * 0.25
                    withAnimation(Motion.gentle) {
                        model.isSessionDrawerOpen = end > width / 2
                        edgeDrag = 0
                    }
                },
                enabled: !nothingOpen && !open))
            #endif
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : Motion.gentle, value: open)
        }
    }

    private func close() {
        withAnimation(Motion.gentle) { model.isSessionDrawerOpen = false }
    }
}

#if os(iOS)
/// UIKit's leading-edge pan, which tracks from the first point and wins over the content's scrolling.
private struct EdgePan: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void
    var ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void
    var enabled = true

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let pan = UIScreenEdgePanGestureRecognizer()
        pan.edges = .left
        pan.isEnabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        pan.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: changed(x)
        case .ended: ended(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
#endif

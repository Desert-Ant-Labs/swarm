import SwiftUI

/// The regular-width layout: sessions and session in a split view, with files or the screen beside
/// them: in the inspector on the Mac, in a column of our own on iPhone and iPad.
/// On the Mac both columns use fixed min and ideal widths, never content sizes, which sent AppKit into a size-constraint loop that crashed the app.
struct SplitRoot<Session: View, Panel: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.isRegularWidth) private var isRegularWidth
    @ViewBuilder var session: () -> Session
    @ViewBuilder var panel: (String) -> Panel

    @State private var windowWidth: CGFloat = 0
    /// The panel just closed, still drawn while its column slides away. Dragged shut, the column
    /// otherwise lost its content mid-collapse and sometimes stopped there as an empty strip.
    /// Let go once the column is gone: a hidden panel kept its toolbar items in the window's toolbar,
    /// such as after switching from a session with files open to one without.
    @State private var closingPanel: String?
    /// The saved panel width, read only on open or session change so the column never chases its own size.
    @State private var panelOpenWidth: CGFloat = PanelWidth.saved(for: nil)
    /// The pins panel's width, its own: narrowing the pins leaves the files as wide as they were.
    @State private var pinsWidth: CGFloat = ColumnLayout.pinsIdealWidth
    /// Closes the panel briefly when switching sessions, since the column only takes its width as it opens.
    @State private var panelReopening = false
    /// The panel hid the sidebar to make room, so closing it brings it back.
    @State private var sidebarTuckedAway = false
    #if os(iOS)
    /// The sidebar's width while its edge is dragged, as dragged: the split view takes it on release.
    @State private var sidebarDragWidth: CGFloat?
    @AppStorage(DefaultsKey.sidebarWidth) private var sidebarWidth = Double(ColumnLayout.sidebarIdealWidth)
    #endif

    /// The selected session's id when its side panel has something to show.
    private var openFiles: String? { model.sessionWithPanel(window.selectedID) }

    var body: some View {
        @Bindable var window = window
        NavigationSplitView(columnVisibility: $window.columns) {
            sessionList
        } detail: {
            session()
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
                        withAnimation(Motion.gentle) { window.columns = .all }
                    },
                    enabled: window.columns == .detailOnly))
                #endif
        }
        #if os(macOS)
        .navigationSplitViewStyle(.balanced)
        #else
        .navigationSplitViewStyle(.automatic)
        #endif
        #if os(iOS)
        .toolbar(removing: .sidebarToggle)
        .overlay(alignment: .leading) { SidebarDragGuide(width: sidebarDragWidth) }
        .withPanelColumn(inspectorShown.wrappedValue && !panelStepsAside ? openFiles : nil, selection: window.selectedID) { id in
            if showsPins {
                ResizablePanel(width: $pinsWidth, limit: panelWidthLimit, minimum: ColumnLayout.pinsMinWidth) { panel(id) }
            } else {
                ResizablePanel(width: $panelOpenWidth, limit: panelWidthLimit) { panel(id) }
            }
        }
        #else
        .inspector(isPresented: inspectorShown) {
            if let id = openFiles ?? closingPanel {
                panel(id)
                    .frame(minWidth: panelMinWidth, idealWidth: ColumnLayout.panelIdealWidth, maxWidth: .infinity, maxHeight: .infinity)
                    .inspectorColumnWidth(min: panelMinWidth, ideal: panelOpenWidth, max: ColumnLayout.panelMaxWidth)
                    .environment(\.panelShowsClose, false)
            }
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        #if os(iOS)
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.trailing - $0.safeAreaInsets.leading > 40 } action: { window.onRail = $0 }
        #endif
        // A session switch shows or hides the panel at once: sliding it shut on the way to a session
        // without files made switching feel slow. The panel's own button still slides it.
        .transaction(value: window.selectedID) { $0.animation = nil }
        .onChange(of: openFiles) { old, new in
            // Kept to slide away only when the panel itself closed, not when the session changed.
            closingPanel = new == nil && old == window.selectedID ? old : nil
            if new == nil, let old, closingPanel == old {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    if closingPanel == old, openFiles == nil { closingPanel = nil }
                }
            }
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
        #if os(iOS)
        .onChange(of: openFiles != nil && panelStepsAside, initial: true) { _, aside in window.panelAside = aside }
        #endif
        .onChange(of: panelContent) { old, new in
            // Pins or the screen opened over files: the sidebar makes room as for a panel opening.
            guard isRegularWidth, old != nil, new != nil, old != new, window.columns != .detailOnly,
                  windowWidth < ColumnLayout.sidebarTuckBreakpoint else { return }
            sidebarTuckedAway = true
            withAnimation(Motion.gentle) { window.columns = .detailOnly }
        }
        .onChange(of: openFiles != nil) { _, open in
            guard isRegularWidth else { return }
            if open, window.columns != .detailOnly, windowWidth < ColumnLayout.sidebarTuckBreakpoint {
                sidebarTuckedAway = true
                withAnimation(Motion.gentle) { window.columns = .detailOnly }
            } else if !open, sidebarTuckedAway {
                sidebarTuckedAway = false
                withAnimation(Motion.gentle) { window.columns = .all }
            }
        }
        .onChange(of: window.selectedID, initial: true) { old, id in
            if id == nil {
                withAnimation(Motion.quick) { window.columns = .all }
                return
            }
            #if os(iOS)
            if old != id, sidebarOverlays, window.columns != .detailOnly {
                withAnimation(Motion.gentle) { window.columns = .detailOnly }
            }
            #endif
        }
    }

    /// The panel shows the pins, which go narrower than files.
    private var showsPins: Bool {
        (openFiles ?? closingPanel).map { model.pinsInPanel.contains($0) && model.screenInPanel[$0] == nil } ?? false
    }

    private var panelMinWidth: CGFloat { showsPins ? ColumnLayout.pinsMinWidth : ColumnLayout.panelMinWidth }

    /// A window too narrow for the sidebar, the session and the panel at once: while the sidebar
    /// shows, the panel steps aside, and it comes back when the sidebar goes. Three columns
    /// squeezed the session to a strip, its text cut off and its toolbar over the sidebar's.
    private var panelStepsAside: Bool {
        #if os(iOS)
        window.columns != .detailOnly && windowWidth < ColumnLayout.sidebarTuckBreakpoint
        #else
        false
        #endif
    }

    /// What the open panel shows, so a change from files to pins or the screen can make room too.
    private var panelContent: String? {
        openFiles.map { id in
            model.screenInPanel[id] != nil ? "screen" : model.pinsInPanel.contains(id) ? "pins" : "files"
        }
    }

    /// The widest the panel drags to: the session keeps its least width beside it.
    private var panelWidthLimit: CGFloat {
        Swift.max(Swift.min(ColumnLayout.panelMaxWidth, windowWidth - ColumnLayout.detailMinWidth), ColumnLayout.panelMinWidth)
    }

    private var inspectorShown: Binding<Bool> {
        Binding(
            get: { isRegularWidth && openFiles != nil && !panelReopening },
            set: { if !$0, !panelReopening, RootView.stillRegular(true), let id = window.selectedID { RootView.closePanel(id, in: model) } })
    }

    private var sessionList: some View {
        SessionListView()
            .environment(\.sidebarVisible, window.columns != .detailOnly)
            .navigationSplitViewColumnWidth(min: ColumnLayout.sidebarMinWidth, ideal: ColumnLayout.sidebarIdealWidth, max: ColumnLayout.sidebarMaxWidth)
            #if os(iOS)
            .sidebarWidth(min: ColumnLayout.sidebarMinWidth, ideal: CGFloat(sidebarWidth), max: ColumnLayout.sidebarMaxWidth, overlay: sidebarOverlays)
            .overlay(alignment: .trailing) {
                if isRegularWidth && !sidebarOverlays {
                    ColumnResizeHandle(edge: .trailing, width: CGFloat(sidebarWidth),
                                       dragging: { sidebarDragWidth = $0 }, ended: sidebarDragEnded)
                }
            }
            .toolbar(removing: .sidebarToggle)
            #endif
    }

    #if os(iOS)
    /// Narrow regular-width windows (such as the Duo or narrow iPad Split View) float the sidebar
    /// over the conversation so opening or closing it never crushes and reflows the thread.
    private var sidebarOverlays: Bool {
        windowWidth > 0 ? windowWidth < ColumnLayout.sidebarOverlayBreakpoint : window.onRail
    }

    private func sidebarDragEnded(_ w: CGFloat) {
        sidebarDragWidth = nil
        if let landing = SidebarResize.landing(w) {
            sidebarWidth = Double(landing)
        } else {
            withAnimation(Motion.gentle) { window.columns = .detailOnly }
        }
    }
    #endif
}

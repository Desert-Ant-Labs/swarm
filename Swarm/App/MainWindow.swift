import SwiftUI

/// A window of sessions. Its session is the scene's value: each window keeps its own across
/// relaunches, and opening a session's window again brings forward the one that shows it.
struct MainWindow: View {
    static let id = "main"

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    #if os(macOS)
    @Environment(\.controlActiveState) private var activeState
    #else
    @Environment(\.scenePhase) private var scenePhase
    #endif
    @Binding var session: String?
    @State private var window: WindowState

    init(session: Binding<String?>) {
        _session = session
        _window = State(initialValue: WindowState(session: session.wrappedValue))
    }

    var body: some View {
        RootView()
            .environment(window)
            .onAppear {
                model.add(window)
                model.openWindowAction = { [openWindow] id in openWindow(id: Self.id, value: id) }
            }
            .onDisappear { model.remove(window) }
            .onChange(of: window.selectedID) { _, id in if session != id { session = id } }
            #if os(macOS)
            .background { WindowReader { window.nsWindow = $0 } }
            .onChange(of: activeState, initial: true) { _, state in if state == .key { model.becameKey(window) } }
            #else
            .onChange(of: scenePhase, initial: true) { _, phase in if phase == .active { model.becameKey(window) } }
            #endif
    }
}

#if os(macOS)
/// Hands over the NSWindow a view is in, once it's in one.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Reader(found: found) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Reader: NSView {
        let found: (NSWindow) -> Void
        init(found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}

/// File › New Window: a window with the session list and no session yet.
struct NewWindowButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Window") { openWindow(id: MainWindow.id) }
            .keyboardShortcut("n", modifiers: [.command, .option])
    }
}
#endif

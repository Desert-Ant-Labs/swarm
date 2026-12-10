import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A file in its own window, opened from the files panel.
struct FileWindowTarget: Codable, Hashable {
    static let windowID = "file"
    let host: String
    let path: String
    /// Opens the window in full screen (Mac).
    var fullScreen = false
}

/// What a file pane offers beyond the panel: full screen, and its own window where the
/// platform has windows. Nil inside a file window or a full-screen file.
struct FileWindowActions {
    var fullScreen: () -> Void
    var newWindow: (() -> Void)?
}

extension EnvironmentValues {
    @Entry var fileWindowActions: FileWindowActions? = nil
    /// In a file's own window, where presenter mode is offered.
    @Entry var isFileWindow = false
}

/// Full Screen and Open in New Window, for a pane's menu.
struct FileWindowMenuItems: View {
    @Environment(\.fileWindowActions) private var actions

    var body: some View {
        if let actions {
            Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right", action: actions.fullScreen)
            if let newWindow = actions.newWindow {
                Button("Open in New Window", systemImage: "macwindow.badge.plus", action: newWindow)
            }
            Divider()
        }
    }
}

/// A menu with only those two and Download, for panes that have no menu of their own.
struct FileWindowMenu: View {
    var doc: RemoteDocument? = nil
    @Environment(\.fileWindowActions) private var actions

    var body: some View {
        if actions != nil || doc != nil {
            Menu {
                FileWindowMenuItems()
                if let doc {
                    Button("Reload", systemImage: "arrow.clockwise") { Task { await doc.reload() } }
                        .keyboardShortcut("r", modifiers: .command)
                    DownloadButton(host: doc.host, path: doc.path)
                    #if os(iOS)
                    if doc.kind == .image { SaveToPhotosButton(host: doc.host, path: doc.path) }
                    #endif
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
            .menuIndicator(.hidden)
        }
    }
}

/// One file with its own stack: links in it open in the same window.
struct FileWindow: View {
    let host: Host
    let path: String
    /// Set for the full-screen cover on iOS; a window closes itself.
    var onClose: (() -> Void)?
    @State private var root: RemoteDocument
    @State private var stack: [RemoteDocument] = []
    @Environment(\.dismissWindow) private var dismissWindow

    init(host: Host, path: String, onClose: (() -> Void)? = nil) {
        self.host = host
        self.path = path
        self.onClose = onClose
        _root = State(initialValue: RemoteDocument.shared(host: host, path: path))
    }

    var body: some View {
        NavigationStack(path: $stack) {
            pane(root, isRoot: true)
                .navigationDestination(for: RemoteDocument.self) { pane($0, isRoot: false) }
        }
        .environment(\.panelShowsClose, onClose != nil)
        .environment(\.isFileWindow, true)
        #if os(macOS)
        // The file's header leads the bar; the system's "File" title pushed it off center.
        .toolbar(removing: .title)
        .navigationTitle(root.name)
        #endif
        .canvasBackground()
    }

    private func pane(_ doc: RemoteDocument, isRoot: Bool) -> some View {
        DocumentPane(doc: doc, isRoot: isRoot,
                     onClose: { onClose?() ?? dismissWindow() },
                     onOpenLink: { follow($0, from: doc) })
            .environment(\.fileWindowActions, nil)
    }

    private func follow(_ link: String, from doc: RemoteDocument) {
        let clean = link.components(separatedBy: "#").first ?? link
        guard !clean.isEmpty else { return }
        let dir = (doc.path as NSString).deletingLastPathComponent
        let target = clean.hasPrefix("/") ? clean : (dir as NSString).appendingPathComponent(clean)
        stack.append(RemoteDocument.shared(host: host, path: (target as NSString).standardizingPath))
    }
}

#if os(macOS)
/// Puts the window it's in into full screen once, when it first appears.
struct EnterFullScreen: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window, !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
#endif

/// The scene for file windows, on the Mac and iPad.
struct FileWindowScene: Scene {
    let model: AppModel

    var body: some Scene {
        WindowGroup("File", id: FileWindowTarget.windowID, for: FileWindowTarget.self) { $target in
            if let target, let host = model.hosts.host(named: target.host) {
                FileWindow(host: host, path: target.path)
                    #if os(macOS)
                    .background { if target.fullScreen { EnterFullScreen() } }
                    .frame(minWidth: 480, minHeight: 360)
                    #endif
                    .environment(model)
                    .tint(Theme.accent)
                    .appAppearance()
            }
        }
        #if os(macOS)
        .defaultSize(width: 900, height: 1000)
        #endif
    }
}

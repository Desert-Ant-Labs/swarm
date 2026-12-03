import SwiftUI

extension View {
    /// Asks for a name, then starts a new terminal on the same machine as `terminal`.
    func newTerminalAlert(name: Binding<String?>, id: String, terminal: TerminalSession) -> some View {
        modifier(NewTerminalAlert(name: name, id: id, terminal: terminal))
    }
}

/// The New Terminal alert, shown while `name` is non-nil.
struct NewTerminalAlert: ViewModifier {
    @Binding var name: String?
    let id: String
    let terminal: TerminalSession
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert("New Terminal", isPresented: Binding(get: { name != nil }, set: { if !$0 { name = nil } })) {
            TextField("Name", text: Binding(get: { name ?? "" }, set: { name = $0 }))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            Button("Start") {
                if let name = name { startTerminal(named: name, beside: terminal) }
                name = nil
            }
            Button("Cancel", role: .cancel) { name = nil }
        } message: {
            Text("A tmux session on \(terminal.host.name), in this session's folder.")
        }
    }

    /// Starts a plain tmux shell on the same machine, in this session's current folder.
    private func startTerminal(named name: String, beside terminal: TerminalSession) {
        Task {
            var folder: String?
            if let s = model.session(id: id) { folder = await RemoteFiles.currentDirectory(of: s, on: terminal.host) }
            else if let shell = model.shell(id: id), !shell.folder.isEmpty { folder = shell.folder }
            model.startSession(name: name, directory: folder, from: id, host: terminal.host)
        }
    }
}

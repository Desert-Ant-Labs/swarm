import SwiftUI

/// Changes the folder an agent's chat works in, such as Desert Ant's `/dir`: a path, checked
/// on the machine as it's typed, then sent to the chat. The Files pane follows the chat there.
struct WorkingFolderSheet: View {
    let conversation: Conversation
    let host: Host
    /// The user's home on the machine, for a path that starts with `~`.
    let home: String
    @State private var path: String
    /// Whether the folder exists on the machine; nil until the check answers.
    @State private var exists: Bool?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(conversation: Conversation, host: Host, home: String) {
        self.conversation = conversation
        self.host = host
        self.home = home
        _path = State(initialValue: PathText.homeAbbreviated(conversation.workingFolder ?? ""))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Folder", text: $path, prompt: Text("~/Developer/project"))
                        .mono(15)
                        .focused($focused)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .onSubmit(change)
                } footer: {
                    Text(note)
                }
            }
            .formStyle(.grouped)
            .sheetForm()
            .navigationTitle("Working Folder")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change", action: change)
                        .disabled(!canChange)
                }
            }
        }
        .task(id: folder) { await check() }
        .onAppear { focused = true }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 180)
        #endif
    }

    private var note: String {
        if exists == false { return "There's no folder at this path on \(host.name)." }
        return "\(conversation.agent.shortName) reads and writes files in this folder, on \(host.name)."
    }

    /// The path as the machine knows it: `~` stands for the home folder.
    private var folder: String {
        let typed = path.trimmingCharacters(in: .whitespaces)
        if typed == "~" { return home }
        if typed.hasPrefix("~/") { return (home as NSString).appendingPathComponent(String(typed.dropFirst(2))) }
        return typed
    }

    private var canChange: Bool { exists == true && folder != conversation.workingFolder }

    private func check() async {
        exists = nil
        guard !folder.isEmpty else { return }
        // A short wait, so a folder isn't looked up at every letter typed.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let found = await RemoteFiles.folderExists(folder, on: host)
        guard !Task.isCancelled else { return }
        exists = found
    }

    private func change() {
        guard canChange else { return }
        let target = folder
        Task { await conversation.useWorkingFolder(target) }
        dismiss()
    }
}

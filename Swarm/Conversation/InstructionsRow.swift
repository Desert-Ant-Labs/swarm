import SwiftUI

/// The folder's instructions, `AGENTS.md`, which the chat reads with every message: opens them,
/// or makes them from one of the CLI's templates.
struct InstructionsRow: View {
    let conversation: Conversation
    /// Notes and prose lead the templates, rather than code.
    let writing: Bool
    let open: (String) -> Void
    @State private var file: String?
    @State private var choosing = false
    @State private var making = false

    var body: some View {
        OpensRow(title: "Instructions", value: making ? "Creating…" : file.map { ($0 as NSString).lastPathComponent } ?? "None",
                 note: file == nil ? Text("Read before every reply.") : nil) {
            if let file { open(file) } else { choosing = true }
        }
        .disabled(making)
        .task { file = await conversation.instructionsFile() }
        .confirmationDialog("Start from a template", isPresented: $choosing, titleVisibility: .visible) {
            ForEach(writing ? ["writing", "notes", "code"] : ["code", "writing", "notes"], id: \.self) { template in
                Button(Self.titles[template] ?? template) { make(template) }
            }
        } message: {
            Text("Saved as AGENTS.md in the working folder. You can change it at any time.")
        }
    }

    private static let titles = ["writing": "Writing", "notes": "Notes", "code": "Code"]

    private func make(_ template: String) {
        making = true
        Task {
            defer { making = false }
            guard let made = await conversation.makeInstructions(template) else { return }
            file = made
            open(made)
        }
    }
}

extension Conversation {
    /// The user's home on the session's machine, for a path typed with `~`.
    var homeFolder: String {
        let parts = session.path.split(separator: "/")
        if parts.count >= 2, ["Users", "home"].contains(parts[0]) { return "/\(parts[0])/\(parts[1])" }
        return "/"
    }

    /// The working folder's instructions, by the names the CLI looks for.
    func instructionsFile() async -> String? {
        guard let root = workingFolder else { return nil }
        #if DEBUG
        if DemoMode.isOn { return nil }
        #endif
        let script = "for f in AGENTS.md agents.md; do p=\(shellQuoted(root))/$f; [ -f \"$p\" ] && printf '%s' \"$p\" && break; done; true"
        let read = RemoteCommand(.script(script), timeout: 10, retry: .idempotent) { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let found = try? await ConnectionPool.shared.run(read, on: host), !found.isEmpty else { return nil }
        return found
    }

    /// Has the chat write the template, so it also starts using it, and returns the file once
    /// it's there. A chat that's replying writes it after.
    func makeInstructions(_ template: String) async -> String? {
        try? await send("/agents init \(template)")
        for _ in 0..<10 {
            if let file = await instructionsFile() { return file }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }
}

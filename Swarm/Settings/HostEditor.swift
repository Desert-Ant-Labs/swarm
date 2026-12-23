import SwiftUI

/// A host as its form edits it: sockets and folder as plain text.
struct HostDraft: Equatable {
    var name = ""
    var address = ""
    var user = Host.defaultUser
    var port = 22
    var sockets = ""
    var folder = ""

    init() {}

    init(_ h: Host) {
        name = h.name
        address = h.address
        user = h.user
        port = h.port
        sockets = h.sockets.joined(separator: " ")
        folder = h.folder ?? ""
    }

    var host: Host {
        let f = folder.trimmingCharacters(in: .whitespaces)
        return Host(name: name.trimmingCharacters(in: .whitespaces),
                    address: address.trimmingCharacters(in: .whitespaces),
                    user: user.trimmingCharacters(in: .whitespaces),
                    port: port,
                    sockets: sockets.split(separator: " ").map(String.init),
                    folder: f.isEmpty ? nil : f)
    }

    /// Whether it has a name and address, and a name no other host has.
    func isValid(among hosts: [Host], replacing original: String?) -> Bool {
        let h = host
        return !h.name.isEmpty && !h.address.isEmpty && (1...65535).contains(h.port)
            && !hosts.contains { $0.name == h.name && $0.name != original }
    }
}

extension AppModel {
    /// Adds a host or saves a changed one. A new address or port may be a different machine, so its key is trusted afresh.
    func saveHost(_ updated: Host, replacing old: Host?) {
        guard let old else {
            hosts.hosts.append(updated)
            return
        }
        if let i = hosts.hosts.firstIndex(where: { $0.name == old.name }) { hosts.hosts[i] = updated }
        if hosts.defaultHostName == old.name { hosts.defaultHostName = updated.name }
        if updated.address != old.address || updated.port != old.port {
            TrustOnFirstUse.forget(old.name)
            TrustOnFirstUse.forget(updated.name)
        } else if updated.name != old.name {
            TrustOnFirstUse.move(from: old.name, to: updated.name)
        }
        Task { await ConnectionPool.shared.drop(old) }
    }

    func removeHost(_ h: Host) {
        hosts.hosts.removeAll { $0.name == h.name }
        Task { await ConnectionPool.shared.drop(h) }
    }

    func forgetHostKeys() {
        for h in hosts.hosts { TrustOnFirstUse.forget(h.name) }
        Task { await ConnectionPool.shared.dropAll() }
    }
}

/// A host's fields, shared by the Mac's host pane and the iOS editor.
struct HostFields: View {
    @Binding var draft: HostDraft

    var body: some View {
        Section {
            field("Name", text: $draft.name, prompt: "machine")
            field("Address", text: $draft.address, prompt: "machine")
            field("User", text: $draft.user, prompt: Host.defaultUser)
            LabeledContent("Port") {
                TextField("Port", value: $draft.port, format: .number.grouping(.never), prompt: Text("22"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
            }
        }
        Section {
            field("Sockets", text: $draft.sockets, prompt: "reachy")
            field("Default Folder", text: $draft.folder, prompt: Host.defaultFolder)
        } footer: {
            Text("Sockets: extra tmux servers (tmux -L), space-separated.")
        }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(prompt))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(label == "Address" ? .URL : .default)
                #endif
                .autocorrectionDisabled()
        }
    }
}

/// One host's editor on iPhone and iPad: pushed from Settings, or in a sheet to add one.
struct HostEditor: View {
    /// Nil when adding a new host.
    let original: Host?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HostDraft

    init(original: Host?) {
        self.original = original
        _draft = State(initialValue: original.map(HostDraft.init) ?? HostDraft())
    }

    var body: some View {
        Form {
            HostFields(draft: $draft)
        }
        .sheetForm()
        .navigationTitle(original?.name ?? "New Host")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if original == nil {
                ToolbarItem(placement: .cancellationAction) { CancelButton { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                ConfirmButton("Save") {
                    model.saveHost(draft.host, replacing: original)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.isValid(among: model.hosts.hosts, replacing: original?.name)
                          || original.map { HostDraft($0) == draft } == true)
            }
        }
    }
}

import SwiftUI

/// The open file before each of the chat's edits, from the chat's history: what going back to one
/// would change, and Restore.
struct VersionsSheet: View {
    let doc: RemoteDocument
    let chat: Conversation
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [FileVersion]?
    @State private var path: [String] = []
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let versions, !versions.isEmpty {
                    List {
                        Section {
                            ForEach(versions) { version in
                                NavigationLink(value: version.id) {
                                    VStack(alignment: .leading, spacing: Space.xxs) {
                                        Text(version.at?.formatted(date: .abbreviated, time: .shortened) ?? "Earlier")
                                        Text("Before \(chat.agent.shortName) \(version.summary)")
                                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        } footer: {
                            if !chat.canRestoreVersions { Text("Restoring a version needs a newer da on \(chat.host.name).") }
                        }
                    }
                } else if versions != nil {
                    EmptyState("No Earlier Versions", symbol: "clock.arrow.circlepath",
                               message: error ?? "\(chat.agent.shortName) keeps a version from before each of its edits.") { EmptyView() }
                } else {
                    Loading().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Versions")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationDestination(for: String.self) { id in
                if let version = versions?.first(where: { $0.id == id }) {
                    VersionPage(doc: doc, chat: chat, version: version) { dismiss() }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CancelButton(title: "Close") { dismiss() } }
            }
        }
        .task {
            do { versions = try await chat.versions(of: doc.path) } catch {
                self.error = RemoteFiles.describe(error, path: doc.path, host: doc.host)
                versions = []
            }
            #if DEBUG
            if let id = DebugFlag.fileVersions.value, versions?.contains(where: { $0.id == id }) == true { path = [id] }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 720, minHeight: 420, idealHeight: 640)
        #endif
    }
}

/// One version as a diff from the file now.
private struct VersionPage: View {
    let doc: RemoteDocument
    let chat: Conversation
    let version: FileVersion
    let done: () -> Void
    @State private var text: String?
    @State private var error: String?
    @State private var restoring = false

    var body: some View {
        Group {
            if let error {
                EmptyState("Can't Use This Version", symbol: "clock.badge.exclamationmark", message: error) { EmptyView() }
            } else if let text, text == doc.text {
                EmptyState("Same as Now", symbol: "equal.circle", message: "\(doc.name) reads the same as this version.") { EmptyView() }
            } else if let text {
                ScrollView {
                    DiffView(changes: [.init(old: doc.text, new: text)], fileName: doc.name, maxLines: 2000).padding(Space.l)
                }
                .documentBackground()
            } else {
                Loading().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(version.at?.formatted(date: .abbreviated, time: .shortened) ?? "Earlier")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if chat.canRestoreVersions {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Restore") { Task { await restore() } }
                        .disabled(restoring || text == nil || text == doc.text || error != nil)
                }
            }
        }
        .task {
            do { text = try await chat.text(of: version) } catch {
                self.error = "The chat's history doesn't have this version's text."
            }
        }
    }

    /// Saves what you have, keeps that in the chat's history, then puts the version in its place.
    private func restore() async {
        guard let text else { return }
        restoring = true
        defer { restoring = false }
        await doc.saveNow()
        guard !doc.isDirty, !doc.conflict else { error = "Save \(doc.name) first."; return }
        guard await chat.record(doc.path, restoring: version) else {
            error = "Couldn't keep the text you have now in the chat's history, so nothing was changed."
            return
        }
        await doc.replace(with: text)
        Haptics.success()
        done()
    }
}

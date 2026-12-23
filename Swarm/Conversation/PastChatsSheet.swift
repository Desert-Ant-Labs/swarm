import SwiftUI

/// The chats saved on the session's machine, this folder's first. Picking one goes on with it here.
struct PastChatsSheet: View {
    let conversation: Conversation
    @Environment(\.dismiss) private var dismiss
    @State private var chats: [PastChat]?
    @State private var failed = false
    @State private var query = ""

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Past Chats")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { ToolbarItem(placement: .cancellationAction) { CancelButton(title: "Close") { dismiss() } } }
        }
        .task { await load() }
        #if os(macOS)
        .frame(width: 520, height: 560)
        .onExitCommand { dismiss() }
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    @ViewBuilder private var content: some View {
        if let chats, !chats.isEmpty {
            let found = Self.matching(query, in: chats)
            let here = found.filter { $0.folder == conversation.workingFolder }
            let elsewhere = found.filter { $0.folder != conversation.workingFolder }
            Form {
                if !here.isEmpty { Section("This Folder") { ForEach(here) { row($0, showsFolder: false) } } }
                if !elsewhere.isEmpty { Section(here.isEmpty ? "All Chats" : "Other Folders") { ForEach(elsewhere) { row($0, showsFolder: true) } } }
            }
            .formStyle(.grouped)
            .sheetForm()
            .searchable(text: $query, prompt: "Search")
            .overlay { if found.isEmpty { EmptyState.search(query) } }
        } else if chats != nil {
            EmptyState("No past chats", symbol: "clock.arrow.circlepath", message: "Chats on \(conversation.host.name) are kept here once you start a new one.")
        } else if failed {
            EmptyState("Couldn\u{2019}t read the chats", symbol: "wifi.exclamationmark", message: "\(conversation.host.name) didn\u{2019}t answer.") {
                EmptyStateSecondaryButton(title: "Try Again", symbol: "arrow.clockwise") { Task { await load() } }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    nonisolated static func matching(_ query: String, in chats: [PastChat]) -> [PastChat] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return chats }
        return chats.filter { chat in
            words.allSatisfy { chat.title.localizedCaseInsensitiveContains($0) || chat.folder?.localizedCaseInsensitiveContains($0) == true }
        }
    }

    /// "Yesterday", "3 hours ago".
    private static func when(_ date: Date) -> String {
        var style = Date.RelativeFormatStyle(presentation: .named)
        style.capitalizationContext = .beginningOfSentence
        return date.formatted(style)
    }

    private func row(_ chat: PastChat, showsFolder: Bool) -> some View {
        Button {
            Haptics.confirm()
            Task { await conversation.reopen(chat) }
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(chat.title).lineLimit(2)
                Text([chat.date.map(Self.when), showsFolder ? chat.folder.map { ($0 as NSString).lastPathComponent } : nil]
                    .compactMap(\.self).joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!conversation.can(.newChat))
    }

    private func load() async {
        failed = false
        let found = await conversation.pastChats()
        chats = found
        failed = found == nil
    }
}

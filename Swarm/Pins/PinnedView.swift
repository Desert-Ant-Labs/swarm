import SwiftUI
import MarkdownUI

/// Your pinned messages, newest first; each opens to read, edit as Markdown, share, or return to its conversation.
struct PinnedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.pins.pins) { pin in
                    NavigationLink(value: pin.url) { PinRow(pin: pin) }
                }
                .onDelete { offsets in
                    offsets.map { model.pins.pins[$0] }.forEach(model.pins.unpin)
                }
            }
            .overlay {
                if model.pins.pins.isEmpty {
                    ContentUnavailableView("No pins yet", systemImage: "pin",
                                           description: Text("Pin a message from its menu to keep it here."))
                }
            }
            .navigationTitle("Pinned")
            .navigationDestination(for: URL.self) { url in
                PinDetail(url: url, onOpenSource: { dismiss() })
            }
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                }
            }
            #endif
            .refreshable { model.pins.reload() }
            .onAppear { model.pins.reload() }
        }
    }
}

private struct PinRow: View {
    let pin: Pin
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(pin.title).font(.body.weight(.medium)).lineLimit(2)
            HStack(spacing: Space.xs) {
                Text(pin.source.session)
                Text(pin.pinned, format: .relative(presentation: .named))
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, Space.xxs)
    }
}

/// One pin: the message rendered, or its Markdown to edit.
private struct PinDetail: View {
    let url: URL
    var onOpenSource: () -> Void
    @Environment(AppModel.self) private var model
    @State private var editing = false
    @State private var text = ""

    private var pin: Pin? { model.pins.pins.first { $0.url == url } }
    /// The session it came from, if it's still running.
    private var session: TmuxSession? {
        guard let pin else { return nil }
        return model.sessions.sessions.first { $0.name == pin.source.session && $0.host == pin.source.host }
    }

    var body: some View {
        Group {
            if let pin {
                if editing {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, Space.m)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.l) {
                            source(pin)
                            Markdown(pin.body)
                                .markdownTheme(.chat)
                                .markdownCodeSyntaxHighlighter(.swarm)
                                .textSelection(.enabled).selectableTextTint()
                        }
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(Space.gutter)
                    }
                }
            }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle(editing ? "Edit" : "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if editing {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finishEditing() }
                }
            } else if let pin {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: pin.url) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Edit", systemImage: "pencil") {
                            text = pin.body
                            editing = true
                        }
                        if let session {
                            Button("Open Session", systemImage: "arrow.uturn.backward") {
                                model.selectedID = session.id
                                onOpenSource()
                            }
                        }
                        Button("Copy", systemImage: "doc.on.doc") { Pasteboard.string = pin.body }
                        Divider()
                        Button("Unpin", systemImage: "pin.slash", role: .destructive) { model.pins.unpin(pin) }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .accessibilityLabel("More")
                }
            }
        }
        .onDisappear { if editing { finishEditing() } }
    }

    private func source(_ pin: Pin) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text("\(pin.source.session) · \(pin.source.host)")
                .font(.footnote.weight(.medium))
            Text("\(pin.source.folder) · \(pin.pinned.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func finishEditing() {
        editing = false
        guard var pin, text != pin.body else { return }
        pin.body = text
        model.pins.save(pin)
    }
}

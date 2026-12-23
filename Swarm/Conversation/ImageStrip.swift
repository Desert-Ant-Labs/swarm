import SwiftUI

/// Images from the paths in a message: square thumbnails for what you sent, the agent's shown whole.
/// Tapping one opens it full size.
struct ImageStrip: View {
    let items: [MediaItem]
    let direction: MediaItem.Direction
    let host: Host?
    /// Replies with one of the images: its bytes, type, and whether to mark it up first.
    var onReply: ((Data, String, Bool) -> Void)? = nil
    @State private var opened: MediaItem?
    /// The image the viewer shows: the one opened, or another the arrow keys stepped to.
    @State private var shown: MediaItem?
    @Environment(\.threadMedia) private var threadMedia
    @Environment(\.imagesUseMessageMenu) private var imagesUseMessageMenu
    @Namespace private var zoom

    init(items: [MediaItem], direction: MediaItem.Direction, host: Host?, onReply: ((Data, String, Bool) -> Void)? = nil) {
        self.items = items
        self.direction = direction
        self.host = host
        self.onReply = onReply
    }

    init(paths: [String], direction: MediaItem.Direction, host: Host?, onReply: ((Data, String, Bool) -> Void)? = nil) {
        self.init(items: paths.map { MediaItem(id: $0, direction: direction, source: .file($0)) },
                  direction: direction, host: host, onReply: onReply)
    }

    var body: some View {
        Group {
            if direction == .sent {
                WrappingRow(spacing: ChatStyle.space(Space.s), alignment: .trailing) {
                    ForEach(items) { item in
                        button(item) { MediaThumb(item: $0, host: host).frame(height: Size.sentThumbnail) }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                    ForEach(items) { item in
                        button(item) { MediaPreview(item: $0, host: host) }
                    }
                }
            }
        }
        #if os(iOS)
        .fullScreenCover(item: $opened) { item in
            viewer(shown ?? item)
                .background { arrowKeys }
                .navigationTransition(.zoom(sourceID: item.id, in: zoom))
        }
        #else
        .sheet(item: $opened) { item in
            macViewer(shown ?? item)
                .background { arrowKeys }
                .fileSheet()
        }
        #endif
        .onChange(of: opened) { _, new in if new == nil { shown = nil } }
        #if DEBUG
        .task {
            guard DebugFlag.openImage.isSet else { return }
            try? await Task.sleep(for: .seconds(3))
            opened = items.first
        }
        #endif
    }

    /// Left and right go to the conversation's image before and after.
    private var arrowKeys: some View {
        Group {
            Button("Previous Image") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Next Image") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func step(_ by: Int) {
        guard let current = shown ?? opened else { return }
        let thread = threadMedia?.items() ?? []
        let all = thread.contains { $0.id == current.id } ? thread : items
        guard let i = all.firstIndex(where: { $0.id == current.id }), all.indices.contains(i + by) else { return }
        shown = all[i + by]
    }

    private func button<Label: View>(_ item: MediaItem, @ViewBuilder label: (MediaItem) -> Label) -> some View {
        Button { shown = nil; opened = item } label: { label(item).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            #if os(iOS)
            .matchedTransitionSource(id: item.id, in: zoom)
            #endif
            .modifier(ImageMenu(enabled: !imagesUseMessageMenu) { menuActions(item) })
            .accessibilityLabel("Open Image")
    }

    /// The image's menu, as buttons for the viewer's ••• menu.
    @ViewBuilder private func actions(_ item: MediaItem, dismiss: Bool = false) -> some View {
        ForEach(menuActions(item, dismiss: dismiss)) { action in
            Button(action.title, systemImage: action.symbol, action: action.action)
        }
    }

    /// Copy the image, or reply with it (marked up first on iPhone and iPad).
    private func menuActions(_ item: MediaItem, dismiss: Bool = false) -> [MenuAction] {
        var items = [MenuAction("Copy Image", symbol: "doc.on.doc") {
            withData(item) { data, ext in Pasteboard.setImage(data, ext: ext) }
        }]
        if let onReply {
            items.append(MenuAction("Reply with Image", symbol: "arrowshape.turn.up.left") {
                withData(item) { data, ext in
                    if dismiss { opened = nil }
                    onReply(data, ext, false)
                }
            })
            #if os(iOS)
            items.append(MenuAction("Mark Up & Reply", symbol: "pencil.tip.crop.circle") {
                withData(item) { data, ext in
                    opened = nil
                    onReply(data, ext, true)
                }
            })
            #endif
        }
        return items
    }

    /// The image's bytes: the ones it came with, or the file's from the host.
    private func withData(_ item: MediaItem, _ use: @escaping (Data, String) -> Void) {
        switch item.source {
        case .inline(let data):
            guard TranscriptImage.ref(in: data) != nil else { use(data, item.fileExtension); return }
            Task {
                guard let bytes = await TranscriptImage.resolve(data, host: host) else { return }
                use(bytes, MediaItem(id: item.id, direction: item.direction, source: .inline(bytes)).fileExtension)
            }
        case .file(let path):
            guard let host else { return }
            Task {
                guard let data = try? await RemoteFiles.readData(path, on: host) else { return }
                use(data, item.fileExtension)
            }
        case .original(let path, let copy):
            Task {
                if let host, let data = try? await RemoteFiles.readData(path, on: host) { use(data, item.fileExtension) }
                else if let copy = await TranscriptImage.resolve(copy, host: host) {
                    use(copy, MediaItem(id: item.id, direction: item.direction, source: .inline(copy)).fileExtension)
                }
            }
        }
    }

    #if os(macOS)
    /// The Mac viewer: the image fills the sheet, with its controls floating over it in glass.
    private func macViewer(_ item: MediaItem) -> some View {
        MediaViewer(item: item, host: host, inset: 68)
            .overlay(alignment: .top) {
                HStack(spacing: ChatStyle.space(Space.m)) {
                    // Neutral glass like the menu beside it: the glass button style fills with the
                    // app's tint on the Mac, a white X on light sage.
                    Button { opened = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
                    .accessibilityLabel("Close")
                    Spacer(minLength: 0)
                    Text(item.path.map { ($0 as NSString).lastPathComponent } ?? "Image")
                        .font(ChatStyle.font(.headline))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, ChatStyle.space(Space.l))
                        .frame(height: 36)
                        .glassEffect(.regular, in: .capsule)
                    Spacer(minLength: 0)
                    // A menu ignores the glass button style on the Mac, so its label carries the glass.
                    Menu { actions(item, dismiss: true) } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Copy or reply with this image")
                    .accessibilityLabel("Image")
                }
                .padding(ChatStyle.space(Space.l))
            }
    }
    #endif

    #if os(iOS)
    private func viewer(_ item: MediaItem) -> some View {
        NavigationStack {
            MediaViewer(item: item, host: host)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { opened = nil } label: { Image(systemName: "xmark") }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityLabel("Close")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu { actions(item, dismiss: true) } label: { Image(systemName: "ellipsis") }
                            .menuIndicator(.hidden)
                            .accessibilityLabel("Image")
                    }
                }
        }
    }
    #endif
}

/// An image's own menu, or none so the message's menu shows instead.
private struct ImageMenu: ViewModifier {
    let enabled: Bool
    let items: () -> [MenuAction]

    func body(content: Content) -> some View {
        if enabled { content.menu(items) } else { content }
    }
}

extension EnvironmentValues {
    /// Images in a message that has its own menu, a queued one's with Send Now and Delete, leave
    /// right-click and long-press to it.
    @Entry var imagesUseMessageMenu = false
}

import SwiftUI
import PhotosUI

/// The images and files going with the next message. Each shows at once and uploads to the host in
/// the background; agents read them from disk, so the message carries their paths.
@MainActor
@Observable
final class ComposerAttachments {
    /// A pasted or picked image, or a dropped file, and where it is on the host.
    struct Item: Identifiable, Equatable {
        enum Content {
            case image(PastedImage)
            case file(URL)
        }
        let id = UUID()
        let content: Content
        var preview: PlatformImage? { if case .image(let image) = content { image.preview } else { nil } }
        /// A file's name; nil for an image.
        var fileName: String? { if case .file(let url) = content { url.lastPathComponent } else { nil } }
        var path: String?
        var failed = false
        var uploading: Bool { path == nil && !failed }

        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.path == b.path && a.failed == b.failed }
    }

    private(set) var items: [Item] = []
    /// Called off when its item is removed.
    @ObservationIgnored private var uploads: [Item.ID: Task<Void, Never>] = [:]
    /// Dropped images still being read, such as a photo on its way from iCloud.
    var reading = 0

    var isEmpty: Bool { items.isEmpty }
    var uploading: Bool { reading > 0 || items.contains(where: \.uploading) }
    var uploadedPaths: [String] { items.compactMap(\.path) }

    /// Shows the image or file at once and copies it to the host, or passes on why it couldn't.
    /// With `replacing`, it takes that item's place (the same image, marked up).
    func add(_ content: Item.Content, to host: Host, replacing old: Item.ID? = nil, failed: @escaping (String) -> Void) {
        var item = Item(content: content)
        if case .file(let url) = content, host.isThisMac { item.path = url.path }
        if let old, let i = items.firstIndex(where: { $0.id == old }) {
            items[i] = item
        } else {
            items.append(item)
        }
        guard item.uploading else { return }
        let id = item.id
        uploads[id] = Task {
            defer { uploads[id] = nil }
            do {
                let path = try await Self.upload(content, to: host)
                if let i = items.firstIndex(where: { $0.id == id }) { items[i].path = path }
            } catch {
                guard let i = items.firstIndex(where: { $0.id == id }) else { return }
                items[i].failed = true
                failed((error as? LocalUpload.Failure)?.errorDescription
                    ?? items[i].fileName.map { "Couldn't send \($0)." } ?? "Couldn't upload the image.")
            }
        }
    }

    static func upload(_ content: Item.Content, to host: Host) async throws -> String {
        switch content {
        case .image(let image):
            let path = try await RemoteFiles.upload(image.data, ext: image.ext, on: host)
            RemoteImageLoader.remember(image.data, at: path, on: host)
            return path
        case .file(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let item = try await Task.detached(priority: .userInitiated) { try LocalUpload(url) }.value
            return try await RemoteFiles.upload(item, on: host)
        }
    }

    func remove(_ id: Item.ID) {
        uploads[id]?.cancel()
        items.removeAll { $0.id == id }
    }

    /// Takes the uploaded items out, for a message about to go.
    func takeUploaded() -> [Item] {
        let sent = items.filter { $0.path != nil }
        let ids = Set(sent.map(\.id))
        items.removeAll { ids.contains($0.id) }
        return sent
    }

    /// An image file picked on the Mac.
    static func image(at url: URL) -> PastedImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let preview = PlatformImage(data: data) else { return nil }
        return PastedImage(data: data, ext: url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased(), preview: preview)
    }

    /// A photo picked from the library.
    static func image(from item: PhotosPickerItem) async -> PastedImage? {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        return PastedImage(data: data, ext: ext, preview: PlatformImage(data: data))
    }

    /// Puts items back in front after a failed send, unless they're still there.
    func putBack(_ sent: [Item]) {
        items.insert(contentsOf: sent.filter { s in !items.contains { $0.id == s.id } }, at: 0)
    }
}

/// The attachments as thumbnails over the field, each with a button to remove it; on iOS a tap marks one up.
struct AttachmentStrip: View {
    let attachments: ComposerAttachments
    let markUp: (ComposerAttachments.Item) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(attachments.items) { item in
                    ZStack(alignment: .topTrailing) {
                        if let name = item.fileName { file(item, named: name) } else { thumbnail(item) }
                        Button {
                            attachments.remove(item.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(ChatStyle.font(10, weight: .bold))
                                .frame(width: ChatStyle.size(20), height: ChatStyle.size(20))
                                .background(.regularMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: 6, y: -6)
                        .accessibilityLabel(item.fileName.map { "Remove \($0)" } ?? "Remove image")
                    }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.top, Space.s)
            .padding(.horizontal, Space.sm)
        }
    }

    private func file(_ item: ComposerAttachments.Item, named name: String) -> some View {
        HStack(spacing: Space.s) {
            Group {
                if item.uploading {
                    ProgressView().controlSize(.small)
                } else if item.failed {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.attention)
                } else {
                    Image(systemName: "doc").foregroundStyle(.secondary)
                }
            }
            .frame(width: Size.rowIcon)
            Text(name)
                .font(ChatStyle.font(.footnote))
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(.horizontal, Space.m)
        .frame(maxWidth: 200, minHeight: 60, maxHeight: 60)
        .background(Theme.fill, in: .rounded(Radius.thumbnail))
        .accessibilityElement(children: .combine)
    }

    private func thumbnail(_ item: ComposerAttachments.Item) -> some View {
        Group {
            if let preview = item.preview {
                Image(platformImage: preview).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: 60, height: 60)
        .background(Theme.fill)
        .clipShape(RoundedRectangle.rounded(Radius.thumbnail))
        #if os(iOS)
        .contentShape(RoundedRectangle.rounded(Radius.thumbnail))
        .onTapGesture { markUp(item) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Mark Up Image")
        #endif
        .overlay {
            if item.uploading {
                RoundedRectangle.rounded(Radius.thumbnail)
                    .fill(Theme.backdrop.opacity(0.25))
                ProgressView().controlSize(.small).tint(Theme.onBackdrop)
            } else if item.failed {
                RoundedRectangle.rounded(Radius.thumbnail)
                    .fill(Theme.backdrop.opacity(0.35))
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.onBackdrop)
            }
        }
    }
}

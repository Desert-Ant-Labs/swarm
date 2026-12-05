import SwiftUI
import PhotosUI

/// The images going with the next message. Each shows at once and uploads to the host in the
/// background; Claude Code reads images from disk, so the message carries their paths.
@MainActor
@Observable
final class ComposerAttachments {
    /// A pasted or picked image and where it landed on the host.
    struct Item: Identifiable, Equatable {
        let id = UUID()
        let image: PastedImage
        var preview: PlatformImage? { image.preview }
        var path: String?
        var failed = false
        var uploading: Bool { path == nil && !failed }

        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.path == b.path && a.failed == b.failed }
    }

    private(set) var items: [Item] = []

    var isEmpty: Bool { items.isEmpty }
    var uploading: Bool { items.contains(where: \.uploading) }
    var uploadedPaths: [String] { items.compactMap(\.path) }

    /// Shows the image at once, for `upload` to send. With `replacing`, it takes that item's
    /// place (the same image, marked up).
    func insert(_ image: PastedImage, replacing old: Item.ID? = nil) -> Item {
        let item = Item(image: image)
        if let old, let i = items.firstIndex(where: { $0.id == old }) {
            items[i] = item
        } else {
            items.append(item)
        }
        return item
    }

    /// Uploads an inserted image to the host; false when that failed.
    func upload(_ item: Item, to host: Host) async -> Bool {
        let image = item.image
        do {
            let path = try await RemoteFiles.upload(image.data, ext: image.ext, on: host)
            RemoteImageLoader.remember(image.data, at: path, on: host)
            if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].path = path }
            return true
        } catch {
            if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].failed = true }
            return false
        }
    }

    func remove(_ id: Item.ID) {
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
                        thumbnail(item)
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
                        .accessibilityLabel("Remove image")
                    }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.top, Space.s)
            .padding(.horizontal, Space.sm)
        }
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

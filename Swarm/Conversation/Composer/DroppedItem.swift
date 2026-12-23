import SwiftUI
import UniformTypeIdentifiers

/// What someone dropped on a session: an image, or on the Mac any other file or a folder.
enum DroppedItem {
    case image(PastedImage)
    case file(URL)

    #if os(macOS)
    static let types: [UTType] = [.fileURL, .image]
    #else
    static let types: [UTType] = [.image]
    #endif

    /// Nil when it couldn't be read, such as a photo that didn't download.
    @MainActor static func read(_ provider: NSItemProvider) async -> DroppedItem? {
        #if os(macOS)
        if provider.canLoadObject(ofClass: URL.self), let url = await url(from: provider), url.isFileURL {
            return ComposerDrop.image(at: url).map(DroppedItem.image) ?? .file(url)
        }
        #endif
        guard let type = imageType(of: provider), let data = await data(from: provider, as: type),
              let preview = PlatformImage(data: data) else { return nil }
        return .image(PastedImage(data: data, ext: type.preferredFilenameExtension ?? "png", preview: preview))
    }

    /// The first format on offer that is an image agents can get: an SVG is text to them.
    static func imageType(of provider: NSItemProvider) -> UTType? {
        provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            .first { $0.conforms(to: .image) && !$0.conforms(to: .svg) }
    }

    @MainActor private static func data(from provider: NSItemProvider, as type: UTType) async -> Data? {
        await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
        }
    }

    #if os(macOS)
    @MainActor private static func url(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
        }
    }
    #endif
}

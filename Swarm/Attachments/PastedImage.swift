import Foundation

/// An image from the pasteboard, ready to upload: screenshots stay PNG, photos keep their JPEG or HEIC bytes.
struct PastedImage {
    let data: Data
    let ext: String
    let preview: PlatformImage?

    /// The image on the general pasteboard, if any.
    static func fromPasteboard() -> PastedImage? {
        guard let (data, ext) = Pasteboard.image() else { return nil }
        return PastedImage(data: data, ext: ext, preview: PlatformImage(data: data))
    }
}

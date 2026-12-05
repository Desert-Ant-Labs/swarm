import Foundation

/// A transcript's image, as the parser hands it on: its bytes, or a stand-in for bytes left on
/// the host. Earlier history comes with stand-ins (see `TranscriptFile`), so a page of screenshots
/// is small, and each image is fetched when its row shows.
enum TranscriptImage {
    /// What the host writes in place of an image's base64: the prefix, then `offset:length`.
    static let standInPrefix = "swarm-ref:"
    /// How a stand-in starts once it's bytes, so it can pass where image data goes.
    private static let magic = Data("swarm-image-ref\n".utf8)

    struct Ref: Equatable {
        var path: String?
        var offset: UInt64
        var length: Int
    }

    /// The image in a base64 field: its bytes, or a stand-in when the host left them there.
    static func data(base64 s: String) -> Data? {
        guard s.hasPrefix(standInPrefix) else { return Data(base64Encoded: s) }
        let parts = s.dropFirst(standInPrefix.count).split(separator: ":")
        guard parts.count == 2, let offset = UInt64(parts[0]), let length = Int(parts[1]) else { return nil }
        return encode(Ref(path: nil, offset: offset, length: length))
    }

    static func encode(_ ref: Ref) -> Data {
        magic + Data("\(ref.offset):\(ref.length)\n\(ref.path ?? "")".utf8)
    }

    /// The stand-in in `data`, or nil for real image bytes.
    static func ref(in data: Data) -> Ref? {
        guard data.starts(with: magic), let text = String(data: data.dropFirst(magic.count), encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = lines.first?.split(separator: ":") ?? []
        guard numbers.count == 2, let offset = UInt64(numbers[0]), let length = Int(numbers[1]) else { return nil }
        let path = lines.count > 1 && !lines[1].isEmpty ? String(lines[1]) : nil
        return Ref(path: path, offset: offset, length: length)
    }

    /// The images with each stand-in told which file its bytes are in, which the parser can't know.
    static func located(_ images: [Data], in path: String) -> [Data] {
        images.map { data in
            guard var found = ref(in: data), found.path == nil else { return data }
            found.path = path
            return encode(found)
        }
    }

    private static let cache = NSCache<NSString, NSData>()

    /// Real image bytes for `data`: as they are, or fetched from the host for a stand-in.
    static func resolve(_ data: Data, host: Host?) async -> Data? {
        guard let ref = ref(in: data) else { return data }
        guard let path = ref.path, let host else { return nil }
        let key = "\(host.name):\(path):\(ref.offset)" as NSString
        if let hit = cache.object(forKey: key) { return hit as Data }
        guard let base64 = try? await TranscriptFile.bytes(in: path, at: ref.offset, length: ref.length, on: host) else { return nil }
        let bytes = await Task.detached { Data(base64Encoded: base64) }.value
        if let bytes { cache.setObject(bytes as NSData, forKey: key) }
        return bytes
    }
}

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

    // MARK: - Fetching

    /// The stand-in replaced a base64 run between `"data":"` or `;base64,` and a closing quote.
    /// Both openings are this long, so the bytes around a run tell whether it's still there.
    private static let openingLength = 8
    private static let openings: Set<String> = [#""data":""#, ";base64,"]
    private static let base64Alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=".utf8)

    /// What a fetch around a stand-in's bytes reads, opening and closing quote included.
    static func window(of ref: Ref) -> (offset: UInt64, length: Int)? {
        guard ref.offset >= UInt64(openingLength), ref.length > 0 else { return nil }
        return (ref.offset - UInt64(openingLength), openingLength + ref.length + 1)
    }

    /// The base64 a stand-in points at, from what `window(of:)` read, or nil when those bytes
    /// are something else now. A transcript rewritten in place, as Claude does when it compacts
    /// a conversation, moves every image, and the old offset then lands in other text.
    static func payload(in read: String, length: Int) -> String? {
        let bytes = Array(read.utf8)
        guard bytes.count == openingLength + length + 1, bytes.last == UInt8(ascii: "\""),
              openings.contains(String(decoding: bytes.prefix(openingLength), as: UTF8.self)) else { return nil }
        let run = bytes.dropFirst(openingLength).dropLast()
        guard run.allSatisfy(base64Alphabet.contains) else { return nil }
        return String(decoding: run, as: UTF8.self)
    }

    /// A reference whose bytes no longer matched its file, found as its image was fetched.
    struct StaleReference: Sendable, Equatable {
        let host: String
        let path: String
    }

    private static let staleNotice = Notification.Name("TranscriptImage.stale")

    /// References found stale from now on, for the reader of that transcript to read it again.
    static func staleReferences() -> AsyncStream<StaleReference> {
        AsyncStream { continuation in
            // The token only goes back to NotificationCenter, which takes it from any thread.
            nonisolated(unsafe) let observer = NotificationCenter.default.addObserver(forName: staleNotice, object: nil, queue: nil) { note in
                if let stale = note.object as? StaleReference { continuation.yield(stale) }
            }
            continuation.onTermination = { _ in NotificationCenter.default.removeObserver(observer) }
        }
    }

    /// NSCache is thread-safe, as its documentation says, but isn't marked Sendable.
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSData>()

    /// Real image bytes for `data`: as they are, or fetched from the host for a stand-in. Nil
    /// when the host didn't answer, or the reference went stale, which it reports so the
    /// thread is read again with fresh ones.
    static func resolve(_ data: Data, host: Host?) async -> Data? {
        guard let ref = ref(in: data) else { return data }
        guard let path = ref.path, let host else { return nil }
        let key = "\(host.name):\(path):\(ref.offset):\(ref.length)" as NSString
        if let hit = cache.object(forKey: key) { return hit as Data }
        guard let window = window(of: ref),
              let read = try? await TranscriptFile.bytes(in: path, at: window.offset, length: window.length, on: host) else { return nil }
        let bytes = await Task.detached { payload(in: read, length: ref.length).flatMap { Data(base64Encoded: $0) } }.value
        guard let bytes else {
            NotificationCenter.default.post(name: staleNotice, object: StaleReference(host: host.name, path: path))
            return nil
        }
        cache.setObject(bytes as NSData, forKey: key)
        return bytes
    }
}

import SwiftUI
import ImageIO

/// Decodes inline images and fetches file ones, caching both.
@MainActor
enum RemoteImageLoader {
    private static let cache = NSCache<NSString, PlatformImage>()
    /// When each cached file was last changed on its host, so a file written again at the same
    /// path, such as a render saved over the last one, is fetched again instead of shown stale.
    private static var versions: [String: Date] = [:]
    /// When each file's date was last checked, so scrolling past a thumbnail doesn't ask every time.
    private static var checked: [String: ContinuousClock.Instant] = [:]
    private static let recheckAfter: Duration = .seconds(10)

    /// An image file on a host over SFTP, cached under "host:path" until the file changes.
    static func image(at path: String, on host: Host) async -> PlatformImage? {
        let key = "\(host.name):\(path)"
        let hit = cache.object(forKey: key as NSString)
        if let hit, let last = checked[key], ContinuousClock.now - last < recheckAfter { return hit }
        checked[key] = .now
        let modified = try? await RemoteFiles.modified(path, on: host)
        if let hit {
            // A copy kept without a date (one you sent) takes the file's date as it is now.
            guard let modified, let known = versions[key] else {
                if let modified { versions[key] = modified }
                return hit
            }
            if known == modified { return hit }
        }
        guard let data = try? await RemoteFiles.readData(path, on: host),
              let image = PlatformImage(data: data) else { return hit }
        cache.setObject(image, forKey: key as NSString)
        versions[key] = modified
        return image
    }

    /// An image you sent, known locally: shown at once instead of fetched back from the host.
    static func remember(_ data: Data, at path: String, on host: Host) {
        guard let image = PlatformImage(data: data) else { return }
        cache.setObject(image, forKey: "\(host.name):\(path)" as NSString)
    }

    /// The image already decoded for an item, if any, so a thumbnail can draw it in its first frame.
    static func cached(_ item: MediaItem, host: Host?) -> PlatformImage? {
        switch item.source {
        case .inline: cache.object(forKey: item.id as NSString)
        case .file(let path): host.flatMap { cache.object(forKey: "\($0.name):\(path)" as NSString) }
        case .original: cache.object(forKey: item.id as NSString)
        }
    }

    /// The image an agent read: the transcript's copy, unless Claude turned a transparent PNG into a
    /// JPEG on black, then the file while its shape still matches. Cached per card, since the agent
    /// may write the file again.
    static func original(at path: String, copy: Data, key: String, on host: Host) async -> PlatformImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        var chosen = copy
        if copy.starts(with: [0xFF, 0xD8]), let data = try? await RemoteFiles.readData(path, on: host),
           ImageFit.hasTransparency(data), sameShape(data, copy) {
            chosen = data
        }
        guard let image = PlatformImage(data: chosen) else { return nil }
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    nonisolated private static func sameShape(_ a: Data, _ b: Data) -> Bool {
        func ratio(_ d: Data) -> Double? {
            guard let s = CGImageSourceCreateWithData(d as CFData, nil),
                  let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
                  let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double, h > 0 else { return nil }
            return w / h
        }
        guard let ra = ratio(a), let rb = ratio(b) else { return false }
        return abs(ra - rb) / rb < 0.01
    }

    /// Decodes inline image bytes once, cached under `key`.
    static func inlineImage(_ data: Data, key: String) -> PlatformImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let image = PlatformImage(data: data) else { return nil }
        cache.setObject(image, forKey: key as NSString)
        return image
    }
}

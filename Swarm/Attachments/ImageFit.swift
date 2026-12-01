import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images on their way to a host, no bigger than an agent looks at: a 12 MP original
/// only slows the upload and bloats the transcript, which keeps every image inline.
enum ImageFit {
    static let maxSide = 2000
    /// Claude Code turns a PNG over about half a megabyte into a JPEG when it reads it,
    /// which turns transparency black; a PNG this size or under stays PNG. Only images with
    /// transparent pixels are held to it, since an opaque one loses nothing as a JPEG.
    static let pngBudget = 450_000
    private static let pngSides = [2000, 1600, 1400, 1200]

    /// The image at most `maxSide` on its longest side and upright; screenshots and transparency stay PNG,
    /// scaled down until they fit `pngBudget`, photos become JPEG.
    /// Keeps the original when it already fits, unless it needs rotating or agents can't read its format.
    static func fitted(_ data: Data, ext: String) -> (data: Data, ext: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return (data, ext) }
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let isPNG = type?.conforms(to: .png) == true
        let readable = isPNG || type?.conforms(to: .jpeg) == true
        let rotated = (props[kCGImagePropertyOrientation] as? Int ?? 1) != 1
        let longest = max(width, height)
        let budgeted = isPNG && data.count > pngBudget && hasTransparency(source)
        if longest <= maxSide, readable, !rotated, !budgeted { return (data, ext) }

        guard let first = encode(source, side: min(longest, maxSide), png: isPNG) else { return (data, ext) }
        var out = first
        if out.png, budgeted {
            for side in pngSides where side < min(longest, maxSide) && out.data.count > pngBudget {
                if let smaller = encode(source, side: side, png: true) { out = smaller }
            }
        } else if out.data.count >= data.count, readable, !rotated {
            return (data, ext)
        }
        return (out.data, out.png ? "png" : "jpg")
    }

    /// Whether any pixel of an encoded image is see-through.
    nonisolated static func hasTransparency(_ data: Data) -> Bool {
        CGImageSourceCreateWithData(data as CFData, nil).map(hasTransparency) ?? false
    }

    /// Whether any pixel is see-through, checked on a small copy.
    nonisolated private static func hasTransparency(_ source: CGImageSource) -> Bool {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 256]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return false }
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return false }
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] < 250 }
    }

    /// The image redrawn at most `side` on its longest side: PNG when asked or when it has
    /// transparency, else JPEG.
    private static func encode(_ source: CGImageSource, side: Int, png wantsPNG: Bool) -> (data: Data, png: Bool)? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let png = wantsPNG || alpha
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, png ? nil : [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (out as Data, png)
    }
}

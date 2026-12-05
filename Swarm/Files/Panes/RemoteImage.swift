import SwiftUI
import MarkdownUI

/// Loads markdown images with file paths from the host over SFTP. MarkdownUI asks for images
/// from its views' bodies, on the main actor, but its protocol predates actor isolation.
@MainActor
struct RemoteImageProvider: @preconcurrency ImageProvider {
    let host: Host

    func makeImage(url: URL?) -> some View {
        Group {
            if let url, url.isFileURL {
                RemoteImage(host: host, path: url.path)
            } else {
                DefaultImageProvider.default.makeImage(url: url)
            }
        }
        .modifier(ImageWidth(width: url?.fragment.flatMap(ImageWidth.parse)))
    }
}

/// The width an <img> asked for: a share of the text column, or points.
struct ImageWidth: ViewModifier {
    enum Width { case share(CGFloat), points(CGFloat) }
    let width: Width?
    @Environment(\.markdownColumnWidth) private var column

    nonisolated static func parse(_ fragment: String) -> Width? {
        guard fragment.hasPrefix("width=") else { return nil }
        let value = fragment.dropFirst("width=".count)
        if value.hasSuffix("pct"), let n = Double(value.dropLast(3)) { return .share(n / 100) }
        if let n = Double(value.replacingOccurrences(of: "px", with: "")) { return .points(n) }
        return nil
    }

    func body(content: Content) -> some View {
        switch width {
        case .share(let share) where column > 0: content.frame(width: (column * share).rounded(.down))
        case .points(let points): content.frame(maxWidth: points)
        default: content
        }
    }
}

extension EnvironmentValues {
    /// The markdown text column's width, for images sized as a share of it.
    @Entry var markdownColumnWidth: CGFloat = 0
}

struct RemoteImage: View {
    let host: Host
    let path: String
    @State private var image: PlatformImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(platformImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle.rounded(Radius.xs))
            } else if failed {
                Label((path as NSString).lastPathComponent, systemImage: "photo")
                    .font(.footnote).foregroundStyle(.tertiary)
            } else {
                RoundedRectangle.rounded(Radius.xs).fill(Theme.surface).frame(height: 120)
                    .overlay { Loading(size: .small) }
            }
        }
        .menu {
            guard let image else { return [] }
            return [MenuAction("Copy Image", symbol: "doc.on.doc") { Pasteboard.setImage(image) }]
        }
        .task(id: path) {
            image = await RemoteImageLoader.image(at: path, on: host)
            failed = image == nil
        }
    }
}

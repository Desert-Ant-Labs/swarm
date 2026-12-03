import SwiftUI

/// The images a conversation shows, in order, with the ids their rows give them, so the
/// viewer can step from one to the next across messages.
enum ThreadMedia {
    static func user(text: String, images: [Data]) -> [MediaItem] {
        images.enumerated().map { MediaItem(id: "pasted-\($0.offset)-\(MediaItem.fingerprint($0.element))", direction: .sent, source: .inline($0.element)) }
            + MediaItem.paths(in: text).map { MediaItem(id: $0, direction: .sent, source: .file($0)) }
    }

    static func assistantPaths(_ text: String) -> [String] {
        MediaItem.paths(in: text).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    /// What a tool step showed, leaving out a read of an image you sent, which shows once already.
    static func tools(_ calls: [ToolCall], sent: Set<String>) -> [MediaItem] {
        calls.filter { !($0.category == .read && sent.contains($0.detail)) }.flatMap { call in
            call.images.enumerated().map { i, data in
                let read = call.category == .read && call.images.count == 1 && !MediaItem.paths(in: call.detail).isEmpty
                return MediaItem(id: "\(call.id)-\(i)", direction: .received,
                                 source: read ? .original(path: call.detail, copy: data) : .inline(data))
            }
        }
    }

    static func items(in blocks: [ChatBlock], sent: Set<String>) -> [MediaItem] {
        var seen = Set<String>()
        return blocks.flatMap { block -> [MediaItem] in
            switch block.content {
            case .user(let text, let images): user(text: text, images: images)
            case .assistant(let text): assistantPaths(text).map { MediaItem(id: $0, direction: .received, source: .file($0)) }
            case .tools(let calls): tools(calls, sent: sent)
            default: []
            }
        }
        .filter { seen.insert($0.id).inserted }
    }
}

/// Builds every image in a conversation when the viewer steps, not on every redraw. One per
/// conversation view: a closure would be a new environment value each render and redraw every
/// row that reads it, where this keeps its identity.
@MainActor
final class ThreadMediaSource {
    private let build: @MainActor () -> [MediaItem]

    init(_ build: @escaping @MainActor () -> [MediaItem]) { self.build = build }

    func items() -> [MediaItem] { build() }
}

extension EnvironmentValues {
    @Entry var threadMedia: ThreadMediaSource? = nil
}

import Foundation

/// A file or a section named in a message, `@notes.md` or `@"my notes.md#First steps"`, by the
/// Desert Ant CLI's rules, which attaches it to the message.
enum FileMention {
    /// What's being typed after the draft's last `@`.
    struct Query: Equatable {
        /// The draft up to the `@`.
        let before: String
        let file: String
        /// Set once a `#` is typed: the section's name so far.
        let heading: String?
    }

    /// The mention the draft ends in, or nil when it doesn't end in one. An `@` inside a word,
    /// as in an email address, isn't one.
    static func query(in draft: String) -> Query? {
        guard let at = draft.lastIndex(of: "@") else { return nil }
        let before = draft[..<at]
        guard before.last.map({ $0.isWhitespace || "([,:`\"'".contains($0) }) ?? true else { return nil }
        var typed = draft[draft.index(after: at)...]
        if typed.first == "\"" {
            typed = typed.dropFirst()
            guard !typed.contains(where: { $0 == "\"" || $0.isNewline }) else { return nil }
        } else if typed.contains(where: { $0.isWhitespace || ",;)]>`".contains($0) }) {
            return nil
        }
        let parts = typed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return Query(before: String(before), file: parts.first ?? "", heading: parts.count > 1 ? parts[1] : nil)
    }

    /// The mention as the message carries it, quoted when it has a space.
    static func token(_ path: String, heading: String? = nil) -> String {
        let name = path + (heading.map { "#" + $0 } ?? "")
        return name.contains(where: \.isWhitespace) ? "@\"\(name)\"" : "@\(name)"
    }

    /// The files that match, best first: a name that starts with what's typed, then a path that
    /// does, then a name and a path that contain it. Files in fewer folders lead.
    static func files(_ query: Query, in all: [String], limit: Int = 6) -> [ComposerSuggestion] {
        let q = query.file.lowercased()
        func rank(_ path: String) -> Int? {
            let path = path.lowercased(), name = (path as NSString).lastPathComponent
            if q.isEmpty || name.hasPrefix(q) { return 0 }
            if path.hasPrefix(q) { return 1 }
            if name.contains(q) { return 2 }
            return path.contains(q) ? 3 : nil
        }
        return all.compactMap { path in rank(path).map { (path, $0, path.count { $0 == "/" }) } }
            .sorted { ($0.1, $0.2, $0.0) < ($1.1, $1.2, $1.0) }
            .prefix(limit).map { path, _, _ in
                let folder = (path as NSString).deletingLastPathComponent
                return ComposerSuggestion(id: path, title: (path as NSString).lastPathComponent, detail: folder,
                                          draft: query.before + token(path) + " ")
            }
    }

    /// A Markdown file's sections that match.
    static func sections(_ query: Query, in text: String, limit: Int = 6) -> [ComposerSuggestion] {
        let q = (query.heading ?? "").lowercased()
        return MarkdownBlocks.headings(in: text).filter { q.isEmpty || $0.title.lowercased().contains(q) }
            .prefix(limit).map {
                ComposerSuggestion(id: "\($0.line)", title: $0.title, detail: "Line \($0.line)",
                                   draft: query.before + token(query.file, heading: $0.title) + " ")
            }
    }
}

/// The files of a chat's folder, for its mentions: listed once and kept for half a minute.
@MainActor
final class MentionFiles {
    private var folder = ""
    private var listed: (files: [String], at: Date)?
    private var texts: [String: (text: String, at: Date)] = [:]
    private static let fresh: TimeInterval = 30

    func suggestions(for query: FileMention.Query, in folder: String, on host: Host) async -> [ComposerSuggestion] {
        if folder != self.folder { (self.folder, listed, texts) = (folder, nil, [:]) }
        guard query.heading != nil else {
            if listed.map({ Date.now.timeIntervalSince($0.at) > Self.fresh }) ?? true,
               let files = try? await RemoteFiles.files(under: folder, on: host) {
                listed = (files, .now)
            }
            return FileMention.files(query, in: listed?.files ?? [])
        }
        let path = folder + "/" + query.file
        if texts[path].map({ Date.now.timeIntervalSince($0.at) > Self.fresh }) ?? true,
           let (text, _) = try? await RemoteFiles.read(path, on: host) {
            texts[path] = (text, .now)
        }
        return FileMention.sections(query, in: texts[path]?.text ?? "")
    }
}

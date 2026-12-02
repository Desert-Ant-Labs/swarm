import Foundation

/// Word completion for the source editor: the language's keywords and the words already in
/// the file, most used first, for the word being typed.
struct Completions {
    private var counts: [String: Int] = [:]
    private var keywords: Set<String> = []

    /// Recounts the file's words; called with the highlighting, not on every key.
    mutating func update(text: String, fileName: String) {
        keywords = CodeHighlighter.keywords(forFile: fileName)
        guard text.utf8.count < 400_000 else { counts = [:]; return }
        var found: [String: Int] = [:]
        var word = ""
        for scalar in text.unicodeScalars {
            if Self.isWord(scalar) {
                word.unicodeScalars.append(scalar)
            } else {
                if word.count >= 3, !(word.first?.isNumber ?? true) { found[word, default: 0] += 1 }
                word = ""
            }
        }
        if word.count >= 3 { found[word, default: 0] += 1 }
        counts = found
    }

    /// The word ending at `location` (UTF-16 offset), when it's at least two letters long.
    static func prefixRange(in text: NSString, at location: Int) -> NSRange? {
        var start = location
        while start > 0, let scalar = Unicode.Scalar(text.character(at: start - 1)), isWord(scalar) { start -= 1 }
        guard location - start >= 2 else { return nil }
        return NSRange(location: start, length: location - start)
    }

    /// Words starting with `prefix`, case-insensitively, without the prefix itself.
    /// A word typed once is the one being typed, so it's left out.
    func matches(for prefix: String, limit: Int) -> [String] {
        let lower = prefix.lowercased()
        var scored: [(String, Int)] = []
        for (word, count) in counts where word.count > prefix.count && word.lowercased().hasPrefix(lower) {
            if count < 2 && !keywords.contains(word) { continue }
            scored.append((word, count + (word.hasPrefix(prefix) ? 1000 : 0)))
        }
        for word in keywords where word.count > prefix.count && word.lowercased().hasPrefix(lower) && counts[word] == nil {
            scored.append((word, 500))
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(limit).map(\.0)
    }

    static func isWord(_ s: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(s) || s == "_"
    }
}

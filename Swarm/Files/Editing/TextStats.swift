import Foundation

/// A piece of writing in numbers: its words, characters and the time it takes to read.
struct TextStats: Equatable, Sendable {
    var words = 0
    var characters = 0

    init() {}

    /// Counts what a reader reads: without front matter, comments, links' addresses and the marks.
    init(markdown: String) {
        let text = Self.prose(markdown)
        words = Self.words(in: text)
        characters = text.count { !$0.isNewline }
    }

    /// At 238 words a minute, the average for reading to yourself.
    var minutes: Int { max(1, Int((Double(words) / 238).rounded())) }

    /// "412 words", or "12 of 412 words" with some selected.
    func label(selected: Int = 0) -> String {
        let unit = words == 1 ? "word" : "words"
        return selected > 0 ? "\(selected.formatted()) of \(words.formatted()) \(unit)" : "\(words.formatted()) \(unit)"
    }

    var detail: String { "\(characters.formatted()) characters · \(minutes) min read" }

    static func words(in text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
        return count
    }

    static func prose(_ markdown: String) -> String {
        var text = FrontMatter.split(markdown).1
        for (pattern, kept) in [
            (#"<!--[\s\S]*?-->"#, ""), (#"(?m)^[ \t]{0,3}(```|~~~).*$"#, ""), (#"!?\[([^\]\n]*)\]\([^)\n]*\)"#, "$1"),
            (#"(?m)^[ \t]*(#{1,6}[ \t]+|(>[ \t]?)+|([-*+]|\d{1,9}[.)])[ \t]+(\[[ xX]\][ \t]+)?)"#, ""), (#"\*\*|__|~~|`"#, ""),
        ] {
            text = text.replacingOccurrences(of: pattern, with: kept, options: .regularExpression)
        }
        return text
    }
}

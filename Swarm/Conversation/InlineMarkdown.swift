import SwiftUI

/// Inline markdown only (no headings or lists), keeping line breaks as typed.
struct InlineMarkdown: View {
    let source: String
    init(_ source: String) { self.source = source }
    @Environment(\.findWord) private var findWord

    var body: some View {
        if let attributed = Self.attributed(source, finding: findWord) { Text(attributed) } else { Text(source) }
    }

    /// The source as styled text with Find's matches lit; nil when it isn't markdown at all.
    static func attributed(_ source: String, finding word: String? = nil) -> AttributedString? {
        guard var text = try? AttributedString(
            markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)) else { return nil }
        if let word { FindMarks.mark(&text, word) }
        return text
    }
}

extension EnvironmentValues {
    /// What Find looks for, set on the current match so its words light up.
    @Entry var findWord: String? = nil
}

/// Lights up what Find looks for inside a message.
enum FindMarks {
    static let color = Theme.attention.opacity(0.3)

    static func mark(_ text: inout AttributedString, _ word: String) {
        var start = text.startIndex
        while start < text.endIndex, let r = text[start...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[r].backgroundColor = color
            start = r.upperBound
        }
    }

    /// Wraps each match in Markdown source in `~~`, which the chat shows as a highlight
    /// while finding. Leaves code, link targets and URLs alone.
    static func mark(markdown: String, _ word: String) -> String {
        guard !word.isEmpty else { return markdown }
        let pattern = NSRegularExpression.escapedPattern(for: word)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return markdown }
        // Inline code, link targets and bare URLs, never marked.
        let protected = try? NSRegularExpression(pattern: #"`[^`]*`|\]\([^)]*\)|<[^>\s]+>|https?://\S+"#)
        var fence: String?
        return markdown.split(separator: "\n", omittingEmptySubsequences: false).map { sub -> String in
            let line = String(sub)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                return line
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence = String(trimmed.prefix(3)); return line }
            if line.hasPrefix("    ") || line.hasPrefix("\t") { return line }
            let ns = line as NSString
            let skip = protected?.matches(in: line, range: NSRange(location: 0, length: ns.length)).map(\.range) ?? []
            var out = line
            for m in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)).reversed()
            where !skip.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
                guard let r = Range(m.range, in: out) else { continue }
                out.replaceSubrange(r, with: "~~" + out[r] + "~~")
            }
            return out
        }.joined(separator: "\n")
    }
}

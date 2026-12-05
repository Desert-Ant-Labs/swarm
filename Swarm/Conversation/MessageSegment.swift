import Foundation

/// A piece of one of your messages: words you typed, or a block you pasted. Each agent's
/// `TranscriptSource.segments(of:)` says how its transcript marks a paste.
enum MessageSegment: Equatable {
    case text(String)
    case pasted(String)

    /// Splits on `<tag …>…</tag …>`, the way an agent that wraps pastes in a tag records them;
    /// an unclosed tag makes the rest one pasted block. Without a tag the text is one segment.
    static func parse(_ text: String, pasteTag tag: String? = nil) -> [MessageSegment] {
        var out: [MessageSegment] = []
        var rest = Substring(text)
        func addText(_ s: Substring) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(.text(t)) }
        }
        while let tag, let open = rest.range(of: "<" + tag) {
            addText(rest[..<open.lowerBound])
            guard let tagEnd = rest[open.upperBound...].firstIndex(of: ">") else { break }
            let bodyStart = rest.index(after: tagEnd)
            if let close = rest[bodyStart...].range(of: "</\(tag)[^>]*>", options: .regularExpression) {
                out.append(.pasted(String(rest[bodyStart..<close.lowerBound]).trimmingCharacters(in: .newlines)))
                rest = rest[close.upperBound...]
            } else {
                out.append(.pasted(String(rest[bodyStart...]).trimmingCharacters(in: .newlines)))
                rest = ""
            }
        }
        addText(rest)
        return out
    }
}

import Foundation

/// File paths in a message made into links that open in the session's file panel.
/// A `:12` line suffix stays in the text and is dropped from the link.
enum FileLinks {
    static let scheme = "swarm-file"

    private static let fileTypes: Set<String> = [
        "md", "markdown", "txt", "swift", "py", "js", "ts", "tsx", "jsx", "json", "yml", "yaml",
        "toml", "sh", "zsh", "html", "css", "rs", "go", "c", "h", "m", "cpp", "java", "kt",
        "rb", "sql", "xml", "plist", "csv", "log", "conf", "ini", "env", "xcconfig",
        "png", "jpg", "jpeg", "gif", "webp", "heic", "pdf", "stl", "scad", "obj", "3mf", "usdz",
    ]

    /// The markdown with its paths linked, leaving fenced code blocks as they are.
    static func linkify(_ markdown: String) -> String {
        guard markdown.contains("/") || markdown.contains("`") else { return markdown }
        var out: [String] = []
        var fenced = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); out.append(line); continue }
            out.append(fenced ? line : linkifyLine(line))
        }
        return out.joined(separator: "\n")
    }

    /// Something a message names that a right-click offers to copy on its own.
    enum Copyable: Equatable, Sendable {
        case path(String)
        case code(String)

        var text: String {
            switch self { case .path(let s), .code(let s): s }
        }
    }

    /// The file paths and inline code in a message, in order, each once, outside fenced code
    /// blocks, which have a menu of their own.
    static func copyables(in markdown: String, limit: Int = 8) -> [Copyable] {
        guard markdown.contains("/") || markdown.contains("`") else { return [] }
        var found: [Copyable] = []
        func add(_ c: Copyable) {
            if found.count < limit, !c.text.isEmpty, !found.contains(c) { found.append(c) }
        }
        var fenced = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); continue }
            guard !fenced else { continue }
            let ns = line as NSString
            var cursor = 0
            func bare(_ text: String) {
                let t = text as NSString
                for m in barePath.matches(in: text, range: NSRange(location: 0, length: t.length)) {
                    let p = t.substring(with: m.range(at: 1))
                    if looksLikeFile(p) { add(.path(stripLine(p))) }
                }
            }
            for m in codeSpan.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                bare(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                add(looksLikeFile(inner) ? .path(stripLine(inner)) : .code(inner))
                cursor = m.range.location + m.range.length
            }
            bare(ns.substring(from: cursor))
        }
        return found
    }

    static func path(of url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        let raw = url.absoluteString.dropFirst(scheme.count + 1)
        return String(raw).removingPercentEncoding
    }

    private static func link(_ text: String, to path: String) -> String {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "/~._-"))) ?? path
        return "[\(text)](\(scheme):\(encoded))"
    }

    private static let trailingLine = NSRegularExpression.fixed(#"(:\d+){1,2}$"#)
    private static let fileChars = NSRegularExpression.fixed(#"^[\w.~/@+\-]+$"#)

    /// `path` without a trailing :line or :line:column.
    private static func stripLine(_ s: String) -> String {
        trailingLine.replacing(in: s, with: "")
    }

    private static func looksLikeFile(_ s: String) -> Bool {
        let p = stripLine(s)
        guard !p.isEmpty, !p.contains(" "), !p.contains("://"),
              fileChars.matches(p) else { return false }
        if p.hasPrefix("/") || p.hasPrefix("~/") { return p.count > 1 && !p.hasSuffix("/") }
        let ext = (p as NSString).pathExtension.lowercased()
        return fileTypes.contains(ext) && (p.contains("/") || !p.hasPrefix("."))
    }

    private static let codeSpan = NSRegularExpression.fixed(#"(?<![\[`])`([^`\n]+)`(?![`\]])"#)
    /// An absolute or ~ path with a file type, not already part of a link or code.
    private static let barePath = NSRegularExpression.fixed(
        #"(?<![\w/(\[`<.:])(~?/[\w.@+\-]+(?:/[\w.@+\-]+)*\.[A-Za-z0-9]{1,8}(?::\d+){0,2})(?![\w/`\]])"#)
    /// A bare http(s) URL whose host has no dot (Tailscale MagicDNS, localhost, LAN hosts).
    /// GFM autolinks only hosts containing a dot, so these need explicit Markdown link syntax.
    private static let singleLabelURL = NSRegularExpression.fixed(
        #"(?<![\w\[`<])(https?://[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?(?::\d{1,5})?(?:/[^\s<>\[\]`"']*)?)(?![\w.`\]])"#)

    private static func isSingleLabelURL(_ s: String) -> Bool {
        let range = NSRange(location: 0, length: (s as NSString).length)
        guard let m = singleLabelURL.firstMatch(in: s, range: range), m.range == range else { return false }
        return URL(string: s)?.host.map { !$0.contains(".") } == true
    }

    /// Trims trailing sentence punctuation from a bare URL while keeping balanced parentheses inside it.
    private static func splitTrailingPunctuation(_ url: String) -> (url: String, trailing: String) {
        var core = url
        var trailing = ""
        while let last = core.last {
            if ".,;:!?".contains(last) {
                trailing.insert(core.removeLast(), at: trailing.startIndex)
            } else if last == ")" {
                let opens = core.filter { $0 == "(" }.count
                let closes = core.filter { $0 == ")" }.count
                if closes > opens {
                    trailing.insert(core.removeLast(), at: trailing.startIndex)
                } else {
                    break
                }
            } else {
                break
            }
        }
        return (core, trailing)
    }

    private static func linkifyLine(_ line: String) -> String {
        var result = ""
        let ns = line as NSString
        var cursor = 0
        for m in codeSpan.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            result += linkBare(before)
            let inner = ns.substring(with: m.range(at: 1))
            let whole = ns.substring(with: m.range)
            if looksLikeFile(inner) {
                result += link(whole, to: stripLine(inner))
            } else if isSingleLabelURL(inner) {
                result += "[\(whole)](\(inner))"
            } else {
                result += whole
            }
            cursor = m.range.location + m.range.length
        }
        result += linkBare(ns.substring(from: cursor))
        return result
    }

    private static func linkBare(_ text: String) -> String {
        guard text.contains("/") else { return text }
        guard text.contains("://") else { return linkBarePaths(text) }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in singleLabelURL.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let start = m.range.location
            // Leave Markdown link destinations `[label](http://...)` alone.
            if start >= 2, ns.substring(with: NSRange(location: start - 2, length: 2)) == "](" { continue }
            let raw = ns.substring(with: m.range(at: 1))
            let (url, trailing) = splitTrailingPunctuation(raw)
            guard URL(string: url)?.host.map({ !$0.contains(".") }) == true else { continue }
            out += linkBarePaths(ns.substring(with: NSRange(location: cursor, length: start - cursor)))
            out += "[\(url)](\(url))\(trailing)"
            cursor = start + m.range.length
        }
        return out + linkBarePaths(ns.substring(from: cursor))
    }

    private static func linkBarePaths(_ text: String) -> String {
        guard text.contains("/") else { return text }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in barePath.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let p = ns.substring(with: m.range(at: 1))
            out += looksLikeFile(p) ? link(p, to: stripLine(p)) : p
            cursor = m.range.location + m.range.length
        }
        return out + ns.substring(from: cursor)
    }
}

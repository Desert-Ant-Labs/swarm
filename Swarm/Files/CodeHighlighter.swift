import SwiftUI
import MarkdownUI

/// Syntax colors for common languages from a small built-in tokenizer, fast enough
/// to color a whole file as it opens.
enum CodeHighlighter {
    struct Language {
        var keywords: Set<String>
        var lineComment: [String]
        var blockComment: (String, String)?
        /// Backticks delimit strings too (JS templates, Go raw strings, shell).
        var backtickStrings = false
        /// Markup: tags and attributes, with CSS and JavaScript inside <style> and <script>.
        var isMarkup = false
        /// CSS: a name before a colon is a property.
        var isCSS = false
    }


    // Close to Xcode's default themes, which most code on these machines is read in.
    static let keyword = Theme.adaptive(light: 0x9B2393, dark: 0xFC5FA3)
    static let string = Theme.adaptive(light: 0xC41A16, dark: 0xFC6A5D)
    static let comment = Theme.adaptive(light: 0x6C7986, dark: 0x7F8C98)
    static let number = Theme.adaptive(light: 0x1C00CF, dark: 0xD0BF69)
    static let type = Theme.adaptive(light: 0x0B4F79, dark: 0x5DD8FF)
    static let call = Theme.adaptive(light: 0x326D74, dark: 0x67B7A4)
    static let tag = Theme.adaptive(light: 0x0E0EFF, dark: 0x6BDFFF)
    static let attribute = Theme.adaptive(light: 0x815F03, dark: 0xD0A8FF)
    static let punctuation = Theme.adaptive(light: 0x8A8D90, dark: 0x8A8F96)


    static func language(for name: String?) -> Language? {
        guard let raw = name?.lowercased(), !raw.isEmpty else { return nil }
        let key = aliases[raw] ?? raw
        return languages[key]
    }

    /// The language for a file's extension, or its whole name (Makefile, Dockerfile).
    static func language(forFile name: String) -> Language? {
        let lower = name.lowercased()
        if lower == "makefile" || lower == "dockerfile" || lower.hasPrefix(".zsh") || lower.hasPrefix(".bash")
            || lower.hasPrefix(".env") || [".gitignore", ".gitattributes", ".editorconfig", ".npmrc", ".profile"].contains(lower) {
            return languages["sh"]
        }
        return language(for: (name as NSString).pathExtension)
    }

    private static let aliases: [String: String] = [
        "swift": "swift", "py": "python", "python": "python", "python3": "python",
        "js": "js", "javascript": "js", "jsx": "js", "mjs": "js", "cjs": "js",
        "ts": "js", "typescript": "js", "tsx": "js",
        "sh": "sh", "bash": "sh", "zsh": "sh", "shell": "sh", "console": "sh", "fish": "sh",
        "go": "go", "golang": "go", "rs": "rust", "rust": "rust",
        "c": "c", "h": "c", "cpp": "c", "cc": "c", "hpp": "c", "c++": "c", "m": "c", "mm": "c", "objc": "c",
        "java": "java", "kt": "java", "kotlin": "java", "cs": "java", "csharp": "java",
        "rb": "ruby", "ruby": "ruby", "json": "json", "jsonl": "json",
        "yml": "yaml", "yaml": "yaml", "toml": "toml", "ini": "toml", "conf": "toml",
        "sql": "sql", "html": "html", "xml": "html", "svg": "html", "plist": "html",
        "css": "css", "scss": "css", "lua": "lua", "php": "php",
        "dockerfile": "sh", "makefile": "sh", "make": "sh", "diff": "diff", "patch": "diff",
        "htm": "html", "xhtml": "html", "vue": "html", "svelte": "html", "entitlements": "html", "storyboard": "html", "xib": "html",
        "env": "sh", "xcconfig": "toml", "cfg": "toml", "properties": "toml", "gradle": "java", "kts": "java",
        "less": "css", "sass": "css", "zig": "rust", "scala": "java", "swiftinterface": "swift", "r": "python", "pyi": "python",
    ]

    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    private static let cLike = (lineComment: ["//"], blockComment: ("/*", "*/"))

    private static let languages: [String: Language] = [
        "swift": Language(keywords: words("import let var func struct class enum protocol extension if else guard switch case default for in while repeat return break continue throw throws rethrows try catch do defer async await actor private fileprivate internal public open static final override mutating nonisolated init deinit self Self super nil true false some any where is as inout typealias associatedtype subscript lazy weak unowned get set willSet didSet @MainActor @Observable @State @Binding @Environment"),
                          lineComment: cLike.lineComment, blockComment: cLike.blockComment),
        "python": Language(keywords: words("import from as def class if elif else for in while return yield break continue pass raise try except finally with lambda and or not is None True False global nonlocal async await del assert match case self"),
                           lineComment: ["#"], blockComment: nil),
        "js": Language(keywords: words("import export from default const let var function return if else for of in while do switch case break continue new class extends super this null undefined true false typeof instanceof try catch finally throw async await yield interface type enum implements public private protected readonly static as keyof declare namespace void"),
                       lineComment: cLike.lineComment, blockComment: cLike.blockComment, backtickStrings: true),
        "sh": Language(keywords: words("if then else elif fi for in do done while until case esac function return local export readonly set unset shift source exit echo printf cd test true false"),
                       lineComment: ["#"], blockComment: nil, backtickStrings: true),
        "go": Language(keywords: words("package import func var const type struct interface map chan go defer return if else for range switch case default break continue select fallthrough goto nil true false iota"),
                       lineComment: cLike.lineComment, blockComment: cLike.blockComment, backtickStrings: true),
        "rust": Language(keywords: words("use mod pub fn let mut const static struct enum trait impl for in where if else match loop while return break continue self Self super crate as ref move async await dyn unsafe true false type"),
                         lineComment: cLike.lineComment, blockComment: cLike.blockComment),
        "c": Language(keywords: words("#include #define #if #ifdef #ifndef #endif #else #pragma int char float double long short unsigned signed void bool const static extern struct union enum typedef if else for while do switch case default break continue return sizeof NULL nullptr true false class public private protected virtual override template typename namespace using new delete auto @interface @implementation @end @property self nil YES NO"),
                      lineComment: cLike.lineComment, blockComment: cLike.blockComment),
        "java": Language(keywords: words("package import class interface enum extends implements public private protected static final abstract void int long double float boolean char byte short new return if else for while do switch case default break continue try catch finally throw throws this super null true false var val fun object when is in override data sealed suspend"),
                         lineComment: cLike.lineComment, blockComment: cLike.blockComment),
        "ruby": Language(keywords: words("def end class module if elsif else unless while until for in do return yield begin rescue ensure raise require require_relative self nil true false and or not then case when attr_accessor"),
                         lineComment: ["#"], blockComment: nil),
        "json": Language(keywords: words("true false null"), lineComment: [], blockComment: nil),
        "yaml": Language(keywords: words("true false null yes no on off"), lineComment: ["#"], blockComment: nil),
        "toml": Language(keywords: words("true false"), lineComment: ["#", ";"], blockComment: nil),
        "sql": Language(keywords: words("select from where and or not insert into values update set delete create table index view drop alter add primary key foreign references join left right inner outer on group by order having limit offset as distinct null is in like between union all case when then else end SELECT FROM WHERE AND OR NOT INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE INDEX DROP ALTER JOIN LEFT INNER ON GROUP BY ORDER HAVING LIMIT AS DISTINCT NULL IS IN LIKE UNION CASE WHEN THEN ELSE END"),
                        lineComment: ["--"], blockComment: cLike.blockComment),
        "html": Language(keywords: [], lineComment: [], blockComment: ("<!--", "-->"), isMarkup: true),
        "css": Language(keywords: words("important media import from to root hover focus active before after not is where has"), lineComment: [], blockComment: cLike.blockComment, isCSS: true),
        "lua": Language(keywords: words("local function end if then else elseif for in do while repeat until return break nil true false and or not"),
                        lineComment: ["--"], blockComment: nil),
        "php": Language(keywords: words("function class public private protected static return if else elseif foreach for while echo new null true false use namespace"),
                        lineComment: ["//", "#"], blockComment: cLike.blockComment),
        "diff": Language(keywords: [], lineComment: [], blockComment: nil),
    ]


    /// The code as one attributed string. Diffs color whole lines; past 200 KB it stays
    /// plain so a large file opens at once.
    static func attributed(_ code: String, language: Language?, isDiff: Bool = false) -> AttributedString {
        var out = AttributedString(code)
        guard code.utf8.count < 200_000 else { return out }
        if isDiff { colorDiff(&out, code); return out }
        guard let language else { return out }
        let found = language.isMarkup ? markupTokens(code[...]) : tokens(code[...], language)
        for (range, color) in found {
            guard let lower = AttributedString.Index(range.lowerBound, within: out),
                  let upper = AttributedString.Index(range.upperBound, within: out) else { continue }
            out[lower..<upper].foregroundColor = color
        }
        return out
    }

    /// The colored ranges of a file's text, for an editor that colors its own storage.
    /// Empty past 200 KB, or for a file in no known language.
    static func spans(_ code: String, fileName: String) -> [(NSRange, Color)] {
        guard code.utf8.count < 200_000 else { return [] }
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "diff" || ext == "patch" {
            var out: [(NSRange, Color)] = []
            var start = code.startIndex
            for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
                let end = code.index(start, offsetBy: line.count)
                let color: Color? = line.hasPrefix("+") && !line.hasPrefix("+++") ? string
                    : line.hasPrefix("-") && !line.hasPrefix("---") ? number
                    : line.hasPrefix("@@") ? type : nil
                if let color { out.append((NSRange(start..<end, in: code), color)) }
                start = end < code.endIndex ? code.index(after: end) : end
            }
            return out
        }
        guard let language = language(forFile: fileName) else { return [] }
        let found = language.isMarkup ? markupTokens(code[...]) : tokens(code[...], language)
        return found.map { (NSRange($0.0, in: code), $0.1) }
    }

    /// Words worth offering while typing: the language's keywords.
    static func keywords(forFile name: String) -> Set<String> {
        language(forFile: name)?.keywords ?? []
    }

    private static func colorDiff(_ out: inout AttributedString, _ code: String) {
        var start = code.startIndex
        for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
            let end = code.index(start, offsetBy: line.count)
            let color: Color? = line.hasPrefix("+") && !line.hasPrefix("+++") ? string
                : line.hasPrefix("-") && !line.hasPrefix("---") ? number
                : line.hasPrefix("@@") ? type : nil
            if let color, let lo = AttributedString.Index(start, within: out), let hi = AttributedString.Index(end, within: out) {
                out[lo..<hi].foregroundColor = color
            }
            start = end < code.endIndex ? code.index(after: end) : end
        }
    }

    /// A `#` comment starts only at a word boundary, and an apostrophe inside a word
    /// doesn't start a string.
    private static func tokens(_ code: Substring, _ lang: Language) -> [(Range<String.Index>, Color)] {
        var found: [(Range<String.Index>, Color)] = []
        var i = code.startIndex
        let end = code.endIndex
        func starts(_ s: String, at at: String.Index) -> Bool { code[at...].hasPrefix(s) }

        while i < end {
            let c = code[i]
            if let line = lang.lineComment.first(where: { starts($0, at: i) }) {
                let boundary = i == code.startIndex || code[code.index(before: i)].isWhitespace || line != "#"
                if boundary {
                    let stop = code[i...].firstIndex(of: "\n") ?? end
                    found.append((i..<stop, comment)); i = stop; continue
                }
            }
            if let (open, close) = lang.blockComment, starts(open, at: i) {
                let from = code.index(i, offsetBy: open.count)
                let stop = code.range(of: close, range: from..<end)?.upperBound ?? end
                found.append((i..<stop, comment)); i = stop; continue
            }
            if c == "\"" || c == "'" || (c == "`" && lang.backtickStrings) {
                if c == "'", i > code.startIndex, code[code.index(before: i)].isLetter { i = code.index(after: i); continue }
                var j = code.index(after: i)
                while j < end, code[j] != c {
                    if code[j] == "\\" { j = code.index(after: j); if j >= end { break } }
                    if code[j] == "\n" && c != "`" { break }
                    j = code.index(after: j)
                }
                let stop = j < end ? code.index(after: j) : end
                found.append((i..<stop, string)); i = stop; continue
            }
            if c.isNumber, i == code.startIndex || !(code[code.index(before: i)].isLetter || code[code.index(before: i)] == "_") {
                var j = i
                while j < end, code[j].isHexDigit || code[j] == "." || code[j] == "_" || code[j] == "x" { j = code.index(after: j) }
                found.append((i..<j, number)); i = j; continue
            }
            if c.isLetter || c == "_" || c == "@" || c == "#" {
                var j = code.index(after: i)
                while j < end, code[j].isLetter || code[j].isNumber || code[j] == "_" || (lang.isCSS && code[j] == "-") { j = code.index(after: j) }
                let word = String(code[i..<j])
                var after = j
                while after < end, code[after] == " " || code[after] == "\t" { after = code.index(after: after) }
                let next = after < end ? code[after] : " "
                if lang.keywords.contains(word) {
                    found.append((i..<j, keyword))
                } else if lang.isCSS, next == ":" {
                    found.append((i..<j, attribute))
                } else if let first = word.first, first.isUppercase, word.count > 1, !lang.keywords.isEmpty {
                    found.append((i..<j, type))
                } else if next == "(", !lang.keywords.isEmpty {
                    found.append((i..<j, call))
                }
                i = j; continue
            }
            i = code.index(after: i)
        }
        return found
    }
}

extension CodeHighlighter {
    /// HTML and XML: comments, tag names, attribute names and values, the angle brackets
    /// quieter, and what's inside <style> and <script> as CSS and JavaScript.
    fileprivate static func markupTokens(_ code: Substring) -> [(Range<String.Index>, Color)] {
        var found: [(Range<String.Index>, Color)] = []
        var i = code.startIndex
        let end = code.endIndex
        func isName(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "-" || c == ":" || c == "_" || c == "." }
        while i < end {
            if code[i...].hasPrefix("<!--") {
                let stop = code.range(of: "-->", range: i..<end)?.upperBound ?? end
                found.append((i..<stop, comment)); i = stop; continue
            }
            guard code[i] == "<" else { i = code.index(after: i); continue }
            var j = code.index(after: i)
            if j < end, code[j] == "/" || code[j] == "!" || code[j] == "?" { j = code.index(after: j) }
            let nameStart = j
            while j < end, isName(code[j]) { j = code.index(after: j) }
            guard j > nameStart else { i = code.index(after: i); continue }
            found.append((i..<nameStart, punctuation))
            found.append((nameStart..<j, tag))
            let name = code[nameStart..<j].lowercased()
            let closing = code[code.index(after: i)] == "/"
            // Attributes until the tag ends.
            while j < end, code[j] != ">" {
                let c = code[j]
                if c == "\"" || c == "'" {
                    let close = code[code.index(after: j)...].firstIndex(of: c) ?? end
                    let stop = close < end ? code.index(after: close) : end
                    found.append((j..<stop, string)); j = stop; continue
                }
                if isName(c) {
                    var k = j
                    while k < end, isName(code[k]) { k = code.index(after: k) }
                    found.append((j..<k, attribute)); j = k; continue
                }
                if c == "=" || c == "/" { found.append((j..<code.index(after: j), punctuation)) }
                j = code.index(after: j)
            }
            guard j < end else { break }
            let tagEnd = code.index(after: j)
            found.append((j..<tagEnd, punctuation))
            i = tagEnd
            // A style or script body in its own language, up to its closing tag.
            if !closing, name == "style" || name == "script" {
                let stop = code.range(of: "</\(name)", options: .caseInsensitive, range: i..<end)?.lowerBound ?? end
                if let inner = languages[name == "style" ? "css" : "js"] {
                    found += tokens(code[i..<stop], inner)
                }
                i = stop
            }
        }
        return found
    }
}

/// Colors markdown code blocks by the language they name.
struct SwarmCodeHighlighter: CodeSyntaxHighlighter {
    func highlightCode(_ code: String, language: String?) -> Text {
        let lang = CodeHighlighter.language(for: language)
        let isDiff = ["diff", "patch"].contains(language?.lowercased() ?? "")
        guard lang != nil || isDiff else { return Text(code) }
        return Text(CodeHighlighter.attributed(code, language: lang, isDiff: isDiff))
    }
}

extension CodeSyntaxHighlighter where Self == SwarmCodeHighlighter {
    static var swarm: Self { SwarmCodeHighlighter() }
}

import SwiftUI

/// The text of one of your messages: inline markdown rendered, and `<pasted_content>` blocks
/// (how Claude Code wraps pastes) shown as a compact card instead of raw tags. Image paths
/// are taken out by the bubble, which shows the images apart.
struct MessageBody: View {
    let text: String
    var host: Host? = nil
    /// Off for a queued message, whose right-click is its own menu rather than the text's.
    @Environment(\.textSelectable) private var selectable

    private func words(_ t: String) -> some View {
        // A step under replies, so the bubble stays compact.
        InlineMarkdown(FileLinks.linkify(t))
            .font(ChatStyle.font(15))
            .lineSpacing(ChatStyle.space(Space.xxs))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            ForEach(Array(MessageSegment.parse(text).enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .text(let t):
                    if selectable {
                        words(t).textSelection(.enabled).selectableTextTint()
                    } else {
                        words(t)
                    }
                case .pasted(let content):
                    PastedCard(content: content)
                }
            }
        }
    }
}

/// Images from the paths in a message: square thumbnails for what you sent, the agent's shown whole.
/// Tapping one opens it full size.
struct ImageStrip: View {
    let items: [MediaItem]
    let direction: MediaItem.Direction
    let host: Host?
    /// Replies with one of the images: its bytes, type, and whether to mark it up first.
    var onReply: ((Data, String, Bool) -> Void)? = nil
    @State private var opened: MediaItem?
    /// The image the viewer shows: the one opened, or another the arrow keys stepped to.
    @State private var shown: MediaItem?
    @Environment(\.threadMedia) private var threadMedia
    @Environment(\.imagesUseMessageMenu) private var imagesUseMessageMenu
    @Namespace private var zoom

    init(items: [MediaItem], direction: MediaItem.Direction, host: Host?, onReply: ((Data, String, Bool) -> Void)? = nil) {
        self.items = items
        self.direction = direction
        self.host = host
        self.onReply = onReply
    }

    init(paths: [String], direction: MediaItem.Direction, host: Host?, onReply: ((Data, String, Bool) -> Void)? = nil) {
        self.init(items: paths.map { MediaItem(id: $0, direction: direction, source: .file($0)) },
                  direction: direction, host: host, onReply: onReply)
    }

    var body: some View {
        Group {
            if direction == .sent {
                WrappingRow(spacing: ChatStyle.space(Space.s), alignment: .trailing) {
                    ForEach(items) { item in
                        button(item) { MediaThumb(item: $0, host: host).frame(height: Size.sentThumbnail) }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                    ForEach(items) { item in
                        button(item) { MediaPreview(item: $0, host: host) }
                    }
                }
            }
        }
        #if os(iOS)
        .fullScreenCover(item: $opened) { item in
            viewer(shown ?? item)
                .background { arrowKeys }
                .navigationTransition(.zoom(sourceID: item.id, in: zoom))
        }
        #else
        .sheet(item: $opened) { item in
            macViewer(shown ?? item)
                .background { arrowKeys }
                .frame(minWidth: 760, idealWidth: 960, minHeight: 540, idealHeight: 720)
        }
        #endif
        .onChange(of: opened) { _, new in if new == nil { shown = nil } }
    }

    /// Left and right go to the conversation's image before and after.
    private var arrowKeys: some View {
        Group {
            Button("Previous Image") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Next Image") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func step(_ by: Int) {
        guard let current = shown ?? opened else { return }
        let thread = threadMedia?.items() ?? []
        let all = thread.contains { $0.id == current.id } ? thread : items
        guard let i = all.firstIndex(where: { $0.id == current.id }), all.indices.contains(i + by) else { return }
        shown = all[i + by]
    }

    private func button<Label: View>(_ item: MediaItem, @ViewBuilder label: (MediaItem) -> Label) -> some View {
        Button { shown = nil; opened = item } label: { label(item).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            #if os(iOS)
            .matchedTransitionSource(id: item.id, in: zoom)
            #endif
            .modifier(ImageMenu(enabled: !imagesUseMessageMenu) { menuActions(item) })
            .accessibilityLabel("Open Image")
    }

    /// The image's menu, as buttons for the viewer's ••• menu.
    @ViewBuilder private func actions(_ item: MediaItem, dismiss: Bool = false) -> some View {
        ForEach(menuActions(item, dismiss: dismiss)) { action in
            Button(action.title, systemImage: action.symbol, action: action.action)
        }
    }

    /// Copy the image, or reply with it (marked up first on iPhone and iPad).
    private func menuActions(_ item: MediaItem, dismiss: Bool = false) -> [MenuAction] {
        var items = [MenuAction("Copy Image", symbol: "doc.on.doc") {
            withData(item) { data, ext in Pasteboard.setImage(data, ext: ext) }
        }]
        if let onReply {
            items.append(MenuAction("Reply with Image", symbol: "arrowshape.turn.up.left") {
                withData(item) { data, ext in
                    if dismiss { opened = nil }
                    onReply(data, ext, false)
                }
            })
            #if os(iOS)
            items.append(MenuAction("Mark Up & Reply", symbol: "pencil.tip.crop.circle") {
                withData(item) { data, ext in
                    opened = nil
                    onReply(data, ext, true)
                }
            })
            #endif
        }
        return items
    }

    /// The image's bytes: the ones it came with, or the file's from the host.
    private func withData(_ item: MediaItem, _ use: @escaping (Data, String) -> Void) {
        switch item.source {
        case .inline(let data):
            guard TranscriptImage.ref(in: data) != nil else { use(data, item.fileExtension); return }
            Task {
                guard let bytes = await TranscriptImage.resolve(data, host: host) else { return }
                use(bytes, MediaItem(id: item.id, direction: item.direction, source: .inline(bytes)).fileExtension)
            }
        case .file(let path):
            guard let host else { return }
            Task {
                guard let data = try? await RemoteFiles.readData(path, on: host) else { return }
                use(data, item.fileExtension)
            }
        case .original(let path, let copy):
            Task {
                if let host, let data = try? await RemoteFiles.readData(path, on: host) { use(data, item.fileExtension) }
                else if let copy = await TranscriptImage.resolve(copy, host: host) {
                    use(copy, MediaItem(id: item.id, direction: item.direction, source: .inline(copy)).fileExtension)
                }
            }
        }
    }

    #if os(macOS)
    /// The Mac viewer: the image fills the sheet, with its controls floating over it in glass.
    private func macViewer(_ item: MediaItem) -> some View {
        MediaViewer(item: item, host: host, inset: 68)
            .overlay(alignment: .top) {
                HStack(spacing: ChatStyle.space(Space.m)) {
                    // Neutral glass like the menu beside it: the glass button style fills with the
                    // app's tint on the Mac, a white X on light sage.
                    Button { opened = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
                    .accessibilityLabel("Close")
                    Spacer(minLength: 0)
                    Text(item.path.map { ($0 as NSString).lastPathComponent } ?? "Image")
                        .font(ChatStyle.font(.headline))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, ChatStyle.space(Space.l))
                        .frame(height: 36)
                        .glassEffect(.regular, in: .capsule)
                    Spacer(minLength: 0)
                    // A menu ignores the glass button style on the Mac, so its label carries the glass.
                    Menu { actions(item, dismiss: true) } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Copy or reply with this image")
                    .accessibilityLabel("Image")
                }
                .padding(ChatStyle.space(Space.l))
            }
    }
    #endif

    #if os(iOS)
    private func viewer(_ item: MediaItem) -> some View {
        NavigationStack {
            MediaViewer(item: item, host: host)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { opened = nil } label: { Image(systemName: "xmark") }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityLabel("Close")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu { actions(item, dismiss: true) } label: { Image(systemName: "ellipsis") }
                            .menuIndicator(.hidden)
                            .accessibilityLabel("Image")
                    }
                }
        }
    }
    #endif
}

extension MessageBody {
    /// The text with image paths taken out, since they show as images.
    static func withoutPaths(_ text: String, _ paths: [String]) -> String {
        paths.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum MessageSegment: Equatable {
    case text(String)
    case pasted(String)

    /// Splits on `<pasted_content …>…</pasted_content …>`; an unclosed tag makes the rest one pasted block.
    static func parse(_ text: String) -> [MessageSegment] {
        var out: [MessageSegment] = []
        var rest = Substring(text)
        func addText(_ s: Substring) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(.text(t)) }
        }
        while let open = rest.range(of: "<pasted_content") {
            addText(rest[..<open.lowerBound])
            guard let tagEnd = rest[open.upperBound...].firstIndex(of: ">") else { break }
            let bodyStart = rest.index(after: tagEnd)
            if let close = rest[bodyStart...].range(of: #"</pasted_content[^>]*>"#, options: .regularExpression) {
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

/// Inline markdown only (no headings or lists), keeping line breaks as typed.
struct InlineMarkdown: View {
    let source: String
    init(_ source: String) { self.source = source }
    @Environment(\.findWord) private var findWord

    var body: some View {
        if let attributed { Text(attributed) } else { Text(source) }
    }

    private var attributed: AttributedString? {
        guard var text = try? AttributedString(
            markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)) else { return nil }
        if let findWord { FindMarks.mark(&text, findWord) }
        return text
    }
}

extension EnvironmentValues {
    /// Whether a message's text can be selected.
    @Entry var textSelectable = true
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
                let r = Range(m.range, in: out)!
                out.replaceSubrange(r, with: "~~" + out[r] + "~~")
            }
            return out
        }.joined(separator: "\n")
    }
}

/// Pasted text folded into one quiet line inside the bubble; tap for all of it.
private struct PastedCard: View {
    let content: String
    /// Split once, since a paste can run to thousands of lines.
    private let lines: [Substring]
    @State private var open = false

    init(content: String) {
        self.content = content
        lines = content.split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// The most lines shown when opened: laying out more stalled the app.
    private static let shownLines = 300
    private var firstLine: String {
        lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.xs) + ChatStyle.space(Space.xxs)) {
                    Image(systemName: "doc.on.clipboard")
                        .font(ChatStyle.font(11, weight: .medium))
                    Text("Pasted · \(lines.count) \(lines.count == 1 ? "line" : "lines")")
                        .fontWeight(.medium)
                        .layoutPriority(1)
                    if !open, !firstLine.isEmpty {
                        Text(firstLine)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(ChatStyle.font(9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .font(ChatStyle.font(13))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Text(lines.count > Self.shownLines ? lines.prefix(Self.shownLines).joined(separator: "\n") : content)
                    .font(ChatStyle.font(14))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineSpacing(ChatStyle.space(Space.xxs))
                    .textSelection(.enabled).selectableTextTint()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, ChatStyle.space(Space.sm))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.track).frame(width: 2)
                    }
                    .transition(.opacity)
                if lines.count > Self.shownLines {
                    Button("Copy All \(lines.count) Lines", systemImage: "doc.on.doc") { Pasteboard.string = content }
                        .buttonStyle(.plain)
                        .font(ChatStyle.font(13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, ChatStyle.space(Space.sm))
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pasted text, \(lines.count) lines")
    }
}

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

    static func path(of url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        let raw = url.absoluteString.dropFirst(scheme.count + 1)
        return String(raw).removingPercentEncoding
    }

    private static func link(_ text: String, to path: String) -> String {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "/~._-"))) ?? path
        return "[\(text)](\(scheme):\(encoded))"
    }

    /// `path` without a trailing :line or :line:column.
    private static func stripLine(_ s: String) -> String {
        s.replacingOccurrences(of: #"(:\d+){1,2}$"#, with: "", options: .regularExpression)
    }

    private static func looksLikeFile(_ s: String) -> Bool {
        let p = stripLine(s)
        guard !p.isEmpty, !p.contains(" "), !p.contains("://"),
              p.range(of: #"^[\w.~/@+\-]+$"#, options: .regularExpression) != nil else { return false }
        if p.hasPrefix("/") || p.hasPrefix("~/") { return p.count > 1 && !p.hasSuffix("/") }
        let ext = (p as NSString).pathExtension.lowercased()
        return fileTypes.contains(ext) && (p.contains("/") || !p.hasPrefix("."))
    }

    private static let codeSpan = try! NSRegularExpression(pattern: #"(?<![\[`])`([^`\n]+)`(?![`\]])"#)
    /// An absolute or ~ path with a file type, not already part of a link or code.
    private static let barePath = try! NSRegularExpression(
        pattern: #"(?<![\w/(\[`<.:])(~?/[\w.@+\-]+(?:/[\w.@+\-]+)*\.[A-Za-z0-9]{1,8}(?::\d+){0,2})(?![\w/`\]])"#)

    private static func linkifyLine(_ line: String) -> String {
        var result = ""
        let ns = line as NSString
        var cursor = 0
        for m in codeSpan.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            result += linkBare(before)
            let inner = ns.substring(with: m.range(at: 1))
            let whole = ns.substring(with: m.range)
            result += looksLikeFile(inner) ? link(whole, to: stripLine(inner)) : whole
            cursor = m.range.location + m.range.length
        }
        result += linkBare(ns.substring(from: cursor))
        return result
    }

    private static func linkBare(_ text: String) -> String {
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

/// An image's own menu, or none so the message's menu shows instead.
private struct ImageMenu: ViewModifier {
    let enabled: Bool
    let items: () -> [MenuAction]

    func body(content: Content) -> some View {
        if enabled { content.menu(items) } else { content }
    }
}

extension EnvironmentValues {
    /// Images in a message that has its own menu, a queued one's with Send Now and Delete, leave
    /// right-click and long-press to it.
    @Entry var imagesUseMessageMenu = false
}

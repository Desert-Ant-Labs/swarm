import SwiftUI
import MarkdownUI

/// A text file to preview, edit, or both side by side, with ⌘E to toggle. Polls for agent
/// edits every 4s while the app is active; the task restarts on scene phase changes, which the loop can't observe.
struct TextPane: View {
    @Bindable var doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void
    var onOpenLink: (String) -> Void
    /// Set for an OpenSCAD design's code, to go back to its model.
    var onShowModel: (() -> Void)? = nil

    private var subtitle: String {
        (doc.isDirty ? "Edited · " : "") + "\(doc.host.name):\(abbreviated(doc.path))"
    }

    enum Mode: String {
        case preview = "Preview", edit = "Edit", split = "Split"
    }

    @State private var mode: Mode = .preview
    @State private var preview: String = ""
    @State private var columnWidth: CGFloat = 0
    @State private var debounce: Task<Void, Never>?
    @Environment(\.isRegularWidth) private var isRegularWidth
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.panelShowsClose) private var hasClose
    /// Wrap long lines, remembered per file extension.
    @State private var wrapLines = false
    /// A narrow panel moves Edit into the menu.
    @State private var narrow = false

    private var wrapKey: String {
        DefaultsKey.fileWrap(ext: (doc.name as NSString).pathExtension.lowercased())
    }

    /// Prose-like files wrap by default; code doesn't.
    private var wrapsByDefault: Bool {
        ["txt", "log", "text", "out", ""].contains((doc.name as NSString).pathExtension.lowercased())
    }

    var body: some View {
        Group {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .background(Theme.canvas.ignoresSafeArea())
                .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { narrow = $0 }
                .paneBar(title: doc.name, subtitle: subtitle, isRoot: isRoot, onClose: onClose) { paneActions }
                .background {
                    Button("") { withAnimation(Motion.quick) { mode = mode == .preview ? .edit : .preview } }
                        .keyboardShortcut("e", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
        }
        .animation(Motion.gentle, value: mode)
        .animation(Motion.gentle, value: loaded)
        .animation(Motion.quick, value: doc.isDirty)
        .task(id: doc.id) {
            wrapLines = UserDefaults.standard.object(forKey: wrapKey) as? Bool ?? wrapsByDefault
            if doc.text.isEmpty { await doc.load() }
            preview = doc.text

        }
        .task(id: "\(doc.id) \(scenePhase)") {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                await doc.refreshIfUnchanged()
                if !doc.isDirty { preview = doc.text }
            }
        }
        .onChange(of: doc.text) { _, new in
            debounce?.cancel()
            debounce = Task {
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { preview = new }
            }
        }
        .alert("Changed on \(doc.host.name)", isPresented: $doc.conflict) {
            Button("Overwrite", role: .destructive) { Task { await doc.save(force: true) } }
            Button("Reload theirs") { Task { await doc.load(); preview = doc.text } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(doc.name) changed since you opened it. Overwrite it with your version, or reload and lose your edits?")
        }
    }

    private func toggleEdit() {
        withAnimation(Motion.quick) { mode = mode == .preview ? .edit : .preview }
    }

    private var loaded: Bool { !doc.text.isEmpty || doc.error != nil }

    /// Save appears only when there's something to save, so no disabled button shows.
    @ViewBuilder private var paneActions: some View {
            if let onShowModel {
                Button(action: onShowModel) { Image(systemName: "cube") }
                    .help("Model")
                    .accessibilityLabel("Show Model")
            }
            if !narrow {
                Button(action: toggleEdit) {
                    Image(systemName: mode == .preview ? "pencil" : "eye")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(mode == .preview ? "Edit" : "Preview")
            }

            if doc.isDirty || doc.saving {
                Button {
                    Task { await doc.save() }
                } label: {
                    if doc.saving {
                        Loading(size: .small)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }
                }
                .disabled(doc.saving)
                .keyboardShortcut("s", modifiers: .command)
                .accessibilityLabel("Save")
            }

            Menu {
                FileWindowMenuItems()
                if narrow {
                    Button(mode == .preview ? "Edit" : "Preview",
                           systemImage: mode == .preview ? "pencil" : "eye", action: toggleEdit)
                    Divider()
                }
                if doc.rendersPreview && isRegularWidth {
                    Toggle("Side by Side", systemImage: "rectangle.split.2x1", isOn: Binding(
                        get: { mode == .split },
                        set: { on in withAnimation(Motion.quick) { mode = on ? .split : .preview } }))
                    Divider()
                }
                if !doc.rendersPreview {
                    Toggle("Wrap Lines", systemImage: "text.word.spacing", isOn: Binding(
                        get: { wrapLines },
                        set: { on in
                            wrapLines = on
                            UserDefaults.standard.set(on, forKey: wrapKey)
                        }))
                    Divider()
                }
                Button("Reload", systemImage: "arrow.clockwise") { Task { await doc.load(); preview = doc.text } }
                Button("Copy Path", systemImage: "doc.on.doc") { Pasteboard.string = doc.path }
                Button("Copy Contents", systemImage: "doc.on.clipboard") { Pasteboard.string = doc.text }
                if hasClose {
                    Divider()
                    Button("Close", systemImage: "xmark", action: onClose)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
            .menuIndicator(.hidden)
    }

    @ViewBuilder private var content: some View {
        if doc.loading && doc.text.isEmpty {
            Loading().frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        } else if let error = doc.error, doc.text.isEmpty {
            LoadFailedState(name: doc.name, symbol: "doc.questionmark", error: error) { await doc.load() }
                .transition(.opacity)
        } else {
            Group {
                switch mode {
                case .preview: previewView
                case .edit: editor
                case .split:
                    HStack(spacing: 0) {
                        editor.background(Theme.surface)
                        previewView
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private var editor: some View {
        TextEditor(text: $doc.text)
            .mono(CodeView.fontSize)
            .scrollContentBackground(.hidden)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .contentMargins(.vertical, Space.m, for: .scrollContent)
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var previewView: some View {
        if doc.isMarkdown {
            markdownView
        } else if doc.isHTML {
            HTMLPreview(html: preview, path: doc.path, host: doc.host)
        } else {
            CodeView(text: preview, fileName: doc.name, wrap: wrapLines)
                #if os(macOS)
                .scrollTopFade()
                #endif
        }
    }

    private var markdownView: some View {
        let (properties, body) = FrontMatter.split(preview)
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !properties.isEmpty { FrontMatterView(properties: properties) }
                Markdown(Self.stripHTML(body),
                         baseURL: URL(fileURLWithPath: (doc.path as NSString).deletingLastPathComponent, isDirectory: true))
                    .markdownImageProvider(RemoteImageProvider(host: doc.host))
                    .markdownTheme(.swarm)
                    .markdownCodeSyntaxHighlighter(.swarm)
                    .textSelection(.enabled).selectableTextTint()
            }
                .frame(maxWidth: Space.readable, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
                .environment(\.markdownColumnWidth, columnWidth)
                .padding(.horizontal, Space.gutter)
                .padding(.top, Space.l)
                .padding(.bottom, Space.xxl)
                .frame(maxWidth: .infinity)
        }
        #if os(macOS)
        .scrollTopFade()
        #endif
        .background(Theme.canvas)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == nil || url.isFileURL {
                onOpenLink(url.isFileURL ? url.path : url.relativeString)
                return .handled
            }
            return url.isSafeToOpenExternally ? .systemAction : .discarded
        })
    }

    /// Strips HTML outside fenced code, since MarkdownUI shows it literally: <img> becomes
    /// a markdown image, other tags drop, and the blank runs they leave collapse to one.
    static func stripHTML(_ md: String) -> String {
        var out = md
        out = out.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        out = imagesAsMarkdown(out)
        // A linked image stays a link, so tapping a screenshot opens the original.
        out = out.replacingOccurrences(of: #"<a\b[^>]*?\bhref="([^"]*)"[^>]*>\s*(!\[[^\]]*\]\([^)\s]*\))\s*</a>"#, with: "[$2]($1)", options: .regularExpression)
        out = out.replacingOccurrences(of: #"<br\s*/?>"#, with: "  \n", options: [.regularExpression, .caseInsensitive])
        var inFence = false
        out = out.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); return String(line) }
            if inFence { return String(line) }
            return String(line).replacingOccurrences(of: #"</?[a-zA-Z][a-zA-Z0-9-]*(\s[^<>]*)?/?>"#, with: "", options: .regularExpression)
        }.joined(separator: "\n")
        var blank = 0
        var fence = false
        out = out.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fence.toggle(); blank = 0; return String(line) }
            if fence { return String(line) }
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blank += 1
                return blank > 1 ? nil : ""
            }
            blank = 0
            return String(line)
        }.joined(separator: "\n")
        return out.trimmingCharacters(in: .newlines)
    }

    /// <img> as a markdown image. A width (24% or 300) rides along in the URL's fragment,
    /// where `MarkdownImage` reads it, since markdown has no image size.
    static func imagesAsMarkdown(_ md: String) -> String {
        let tag = /<img\b[^>]*>/
        return md.replacing(tag) { match in
            let html = String(match.output)
            func attribute(_ name: String) -> String? {
                (try? Regex(#"\b\#(name)="([^"]*)""#).firstMatch(in: html))
                    .flatMap { $0.output[1].substring.map(String.init) }
            }
            guard let src = attribute("src") else { return "" }
            let alt = attribute("alt") ?? ""
            // "%" isn't valid in a URL, so a share is written as "pct".
            let width = attribute("width").map { "#width=" + $0.replacingOccurrences(of: "%", with: "pct") } ?? ""
            return "![\(alt)](\(src)\(width))"
        }
    }

    private func abbreviated(_ path: String) -> String {
        path.replacingOccurrences(of: #"^/(Users|home)/[^/]+"#, with: "~", options: .regularExpression)
    }
}

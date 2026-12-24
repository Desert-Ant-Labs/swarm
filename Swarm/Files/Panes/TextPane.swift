import SwiftUI
import MarkdownUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// A text file to preview, edit, or both side by side, with ⌘E to toggle.
struct TextPane: View {
    @Bindable var doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void
    var onOpenLink: (String) -> Void
    /// Set for an OpenSCAD design's code, to go back to its model.
    var onShowModel: (() -> Void)? = nil

    private var subtitle: String {
        let place = "\(doc.host.name):\(abbreviated(doc.path))"
        if doc.savesItself {
            if doc.error != nil, doc.isDirty { return "Not saved · \(place)" }
            return mode == .preview ? place : stats.label(selected: editor.selectedWords)
        }
        return (doc.isDirty ? "Edited · " : "") + place
    }

    enum Mode: String {
        case preview = "Preview", edit = "Edit", split = "Split"
    }

    #if DEBUG
    @State private var mode: Mode = DebugFlag.fileEdit.isSet ? .edit : .preview
    #else
    @State private var mode: Mode = .preview
    #endif
    @State private var preview: String = ""
    /// The line the editor opens at, chosen from a block of the rendered file.
    @State private var editLine: Int?
    @State private var columnWidth: CGFloat = 0
    /// Where the rendered document is scrolled to, shared with the editor so each opens where the other was.
    @State private var place = DocumentPlace()
    /// Where each heading starts, by its line, for Left and Right in a presentation.
    @State private var headingTops: [Int: CGFloat] = [:]
    @State private var editor = EditorController()
    @State private var stats = TextStats()
    @State private var marks: [EditorMark] = []
    /// The agent at work when the file last changed on the host.
    @State private var changedBy: String?
    @State private var agentWorkedAt: Date?
    @State private var showsChange = false
    /// Changed lines on screen in the preview, by block.
    @State private var changedInView: Set<Int> = []
    @State private var noticeHeld = false
    /// The line of a code file to bring into view.
    @State private var codeLine: Int?
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsVersions = false
    @State private var debounce: Task<Void, Never>?
    @Environment(\.isRegularWidth) private var isRegularWidth
    @Environment(\.panelShowsClose) private var hasClose
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.railSession) private var railSession
    /// Multi-select state for picking Markdown blocks to copy or export.
    @State private var selection = MarkdownBlockSelection()
    @State private var drag = MarkdownDragTracker()
    @GestureState private var selectionDragActive = false
    /// Brief pill shown after copying a block, section, or document as an image.
    @State private var copiedLabel: String?
    /// Image tapped in the rendered Markdown, shown in a zoomable preview with Share.
    @State private var previewImage: MarkdownPreviewImage?
    /// Wrap long lines, remembered per file extension.
    @State private var wrapLines = false
    /// Large type for notes on a call or a shared screen, per window.
    @SceneStorage("files.presenter") private var presenterMode = false
    @Environment(\.isFileWindow) private var isFileWindow
    @Environment(\.fileChat) private var chat
    private var lockBook: LockBook? { chat?.lockBook }
    private var presenting: Bool { presenterMode && isFileWindow }
    static let presenterSize: CGFloat = 28
    /// A narrow panel moves Edit into the menu. The Mac's toolbar folds its items itself.
    @State private var narrow = false
    /// Raised to open the editor's find bar; back to 0 when editing ends, so a new editor
    /// doesn't open it again.
    @State private var findRequest = 0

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
                // With room of its own rather than over the text, so it doesn't hide the lines it's
                // about, and at the end, so the text stays where it is as the notice goes.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !presenting, mode == .preview, showsNotice {
                        notice
                            .padding(.horizontal, Space.m)
                            .padding(.bottom, FormatBar.margin)
                    }
                }
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .documentBackground()
                #if os(iOS)
                .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { narrow = $0 }
                #endif
                .paneBar(title: doc.name, subtitle: subtitle, isRoot: isRoot, hasOwnMenu: true, onClose: onClose, tools: { paneTools }) { paneActions }
                .environment(\.parentFolderShortcutEnabled, mode == .preview)
                .background {
                    Button("") { toggleEdit() }
                        .keyboardShortcut("e", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                    if mode != .preview {
                        // ⌘S saves and keeps editing.
                        Button("Save") { Task { await doc.save() } }
                            .keyboardShortcut("s", modifiers: .command)
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                    if isFileWindow {
                        Button("") { togglePresenter() }
                            .keyboardShortcut("p", modifiers: [.command, .shift])
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                }
        }
        .animation(Motion.gentle, value: doc.news)
        .task(id: seenNews) {
            // Once it's been in front of someone for a while, it's news no more.
            guard seenNews != nil else { return }
            try? await Task.sleep(for: Self.seenAfter)
            if !Task.isCancelled { doc.markNewsSeen() }
        }
        .animation(Motion.gentle, value: doc.conflict)
        .task(id: doc.goTo) {
            guard let line = doc.goTo else { return }
            // The text it's in is laid out first.
            for _ in 0..<40 where preview != doc.text || (doc.isMarkdown && mode != .edit && place.tops.isEmpty) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            if mode != .preview { editor.show(line: line, focus: false) }
            if mode != .edit, doc.isMarkdown { withAnimation(Motion.gentle) { place.show(line: line) } }
            codeLine = line
            doc.goTo = nil
        }
        .sheet(isPresented: $showsChange) {
            if let change = doc.hostChange {
                ChangeSheet(title: change.summary(by: changedBy, on: doc.host.name), name: doc.name,
                            change: .init(old: change.before, new: change.after),
                            action: change.canUndo ? ("Undo", { Task { await doc.undoHostChange() } }) : nil)
            }
        }
        .sheet(isPresented: $showsVersions) {
            if let chat { VersionsSheet(doc: doc, chat: chat) }
        }
        .onChange(of: chat?.working) { was, _ in if was == true { agentWorkedAt = .now } }
        .onChange(of: doc.hostChange) { _, change in
            guard change != nil else { return }
            // A check runs every 2s, so an agent's edit may show just after it finished.
            let recent = agentWorkedAt.map { Date.now.timeIntervalSince($0) < 10 } ?? false
            changedBy = chat.flatMap { $0.working || recent ? $0.agent.shortName : nil }
        }
        .onChange(of: MarkSource(text: mode == .preview ? "" : doc.text, locks: lockBook?.stored ?? [], change: doc.newChange)) { updateMarks() }
        .onChange(of: mode) { old, new in
            if new == .preview {
                editLine = nil; findRequest = 0
                if let line = editor.topLine ?? editor.selectedLines?.lowerBound, old == .edit { comeBack(to: line) }
            } else {
                updateMarks()
            }
            if new == .edit { selection.clear() }
        }
        .onChange(of: presenting) { _, on in if on { selection.clear() } }
        .animation(Motion.gentle, value: loaded)
        .animation(Motion.quick, value: doc.isDirty)
        .task(id: lockBook.map(ObjectIdentifier.init)) {
            // The chat's locks, read again while the file is open, since the chat moves them with their text.
            guard let lockBook else { return }
            doc.onSave = { [weak lockBook, path = doc.path] before, after in
                Task { await lockBook?.carry(path, from: before, to: after) }
            }
            while !Task.isCancelled {
                await lockBook.refresh()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .task(id: doc.id) {
            selection.clear()
            previewImage = nil
            wrapLines = UserDefaults.standard.object(forKey: wrapKey) as? Bool ?? wrapsByDefault
            if doc.text.isEmpty { await doc.load() }
            preview = doc.text
            #if DEBUG
            // A line to start typing on, which brings up the keyboard.
            if mode == .edit, let line = Int(DebugFlag.fileEdit.value ?? ""), line > 1 { editLine = line }
            showsVersions = DebugFlag.fileVersions.isSet
            if DebugFlag.fileChange.value == "conflict" {
                doc.conflict = true
            } else if DebugFlag.fileChange.value == "step" {
                let steps = chat?.blocks.flatMap { if case .tools(let calls) = $0.content { calls } else { [ToolCall]() } } ?? []
                if let step = steps.last(where: { !$0.edits.isEmpty && $0.detail.hasSuffix(doc.name) }) {
                    await doc.pointOut(step.edits, by: chat?.agent.shortName ?? "")
                }
            } else if DebugFlag.fileChange.isSet {
                agentWorkedAt = .now
                doc.demoHostChange { $0.replacingOccurrences(of: "Our 18 specialized models run up to 3x faster than generic runtimes, on the device.", with: "Our 18 specialized models run on the device, up to 3x faster than generic runtimes.\n\nThey start in under a second.") }
                if DebugFlag.fileChange.value == "undone" { _ = doc.takeOut() }
            }
            #endif
        }
        .task(id: preview) {
            guard doc.savesItself else { return }
            let text = preview
            stats = await Task.detached { TextStats(markdown: text) }.value
        }
        .reloadsFromHost(doc)
        .onChange(of: doc.version) { _, _ in preview = doc.text }
        .onChange(of: doc.text) { _, new in
            debounce?.cancel()
            debounce = Task {
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { preview = new }
            }
        }
    }

    /// What the editor's marks are made from.
    private struct MarkSource: Equatable {
        let text: String
        let locks: [LineLock]
        let change: HostChange?
    }

    private func updateMarks() {
        guard mode != .preview, doc.isMarkdown else { return }
        let changed = doc.newChange?.lines(in: doc.text) ?? []
        marks = changed.map { EditorMark(lines: $0, kind: .change) }
            + locks(in: doc.text).map { EditorMark(lines: $0.start...max($0.start, $0.end), kind: .lock($0)) }
        // The text view takes the text in this same update, and the marks after it.
        DispatchQueue.main.async { editor.mark(marks) }
    }

    /// Scrolls the preview to where the editor was, once its blocks are laid out.
    private func comeBack(to line: Int) {
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            place.show(line: line)
        }
    }

    /// Goes to a line of the file, in whichever view shows.
    private func go(to line: Int) {
        if mode != .preview { editor.show(line: line, focus: true) }
        if mode != .edit { withAnimation(Motion.gentle) { place.show(line: line) } }
    }

    /// Searches the file in the editor's find bar, opening the editor when only the preview shows.
    private func find() {
        guard !presenting else { return }
        if mode == .preview { edit(at: place.topLine) }
        findRequest += 1
    }

    private func toggleEdit() {
        guard !presenting else { return }
        guard mode == .preview else { return finishEditing() }
        if doc.isMarkdown { edit(at: place.topLine) } else { withAnimation(Motion.quick) { mode = .edit } }
    }

    /// Editing ends with the checkmark: it saves what changed, then shows the preview again.
    /// A save that fails or meets a conflict keeps the editor open, with the conflict's question.
    private func finishEditing() {
        if doc.savesItself, !doc.conflict {
            preview = doc.text
            withAnimation(Motion.quick) { mode = .preview }
            Task { await doc.saveNow() }
            return
        }
        Task {
            if doc.isDirty { await doc.save() }
            guard !doc.isDirty else { return }
            withAnimation(Motion.quick) { mode = .preview }
        }
    }

    private func togglePresenter() {
        withAnimation(Motion.gentle) {
            presenterMode.toggle()
            if presenterMode { mode = .preview }
        }
    }

    private var loaded: Bool { !doc.text.isEmpty || doc.error != nil }

    private var doneButton: some View {
        Button("Done", systemImage: "checkmark", action: finishEditing)
            .disabled(doc.saving && !doc.savesItself)
            .keyboardShortcut(.return, modifiers: .command)
            .help(doc.isDirty && !doc.savesItself ? "Save and Preview" : "Done")
    }

    /// Done, which stays when the Duo's rail has room for one button, and on the Mac's toolbar
    /// Find. Side by Side is only in the ••• menu.
    @ToolbarContentBuilder private var paneTools: some ToolbarContent {
        #if os(macOS)
        if !presenting {
            ToolbarItem(placement: .automatic) {
                Button("Find", systemImage: "magnifyingglass", action: find).help("Find")
            }
            .toolbarPriority(.low)
        }
        #endif
        if !presenting, mode != .preview {
            ToolbarItem(placement: .confirmationAction) { doneButton }
                .toolbarPriority(.high)
        }
    }

    /// Editing shows a checkmark that saves and ends editing. Save on its own appears only for
    /// edits left after a failed save.
    @ViewBuilder private var paneActions: some View {
            if let onShowModel {
                Button(action: onShowModel) { Image(systemName: "cube") }
                    .help("Model")
                    .accessibilityLabel("Show Model")
            }
            if !narrow, !presenting, mode == .preview {
                Button(action: toggleEdit) { Image(systemName: "pencil") }
                    .accessibilityLabel("Edit")
            }

            if mode == .preview, (doc.isDirty || doc.saving) && !presenting, !doc.savesItself || doc.error != nil {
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
                if doc.isMarkdown, !presenting {
                    Section("\(stats.label()) · \(stats.detail)") { outlineMenu }
                }
                FileWindowMenuItems()
                if isFileWindow {
                    Toggle(isOn: Binding(get: { presenterMode }, set: { _ in togglePresenter() })) {
                        Label("Presenter Mode", systemImage: "textformat.size")
                    }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    Divider()
                }
                if narrow, !presenting, mode == .preview {
                    Button("Edit", systemImage: "pencil", action: toggleEdit)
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
                if !presenting {
                    Button("Find", systemImage: "magnifyingglass", action: find)
                }
                Button("Reload", systemImage: "arrow.clockwise") { Task { await doc.reload() } }
                    .keyboardShortcut("r", modifiers: .command)
                if doc.isMarkdown, !presenting, mode != .edit {
                    Button("Select…", systemImage: "checkmark.circle") {
                        withAnimation(Motion.quick) { selection.begin() }
                    }
                }
                if !presenting, doc.hostChange != nil {
                    Button("Last Change…", systemImage: "pencil.line") { showsChange = true }
                }
                if !presenting, chat?.historyPath(doc.path) != nil {
                    Button("Versions…", systemImage: "clock.arrow.circlepath") { showsVersions = true }
                }
                Button("Copy Path", systemImage: "doc.on.doc") { Pasteboard.string = doc.path }
                Button("Copy Contents", systemImage: "doc.on.clipboard") { Pasteboard.string = doc.text }
                if doc.isMarkdown {
                    Button("Copy as Rich Text", systemImage: "doc.richtext") {
                        let (_, body) = FrontMatter.split(preview)
                        Pasteboard.setMarkdownRichText(body)
                        Haptics.success()
                        flash("Copied rich text")
                    }
                    Button("Copy as Image", systemImage: "photo") { copyDocumentAsImage() }
                    Button("Share Image…", systemImage: "square.and.arrow.up") { exportDocumentAsImage() }
                }
                DownloadButton(host: doc.host, path: doc.path)
                if hasClose {
                    Divider()
                    Button("Close", systemImage: "xmark", action: onClose)
                }
                #if os(iOS)
                if let railSession {
                    RailSessionOverflowSection(id: railSession)
                }
                #endif
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
            .menuIndicator(.hidden)
    }

    /// The file's headings, indented by level; choosing one goes to it.
    @ViewBuilder private var outlineMenu: some View {
        let headings = MarkdownBlocks.headings(in: preview)
        if headings.count > 1 {
            Menu("Go to Section", systemImage: "list.bullet.indent") {
                let top = headings.map(\.level).min() ?? 1
                ForEach(headings, id: \.line) { heading in
                    Button(String(repeating: "    ", count: heading.level - top) + heading.title) { go(to: heading.line) }
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if doc.loading && doc.text.isEmpty {
            Loading().frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        } else if let error = doc.error, doc.text.isEmpty {
            LoadFailedState(name: doc.name, host: doc.host, symbol: "doc.questionmark", error: error) { await doc.load() }
                .transition(.opacity)
        } else {
            Group {
                switch presenting ? .preview : mode {
                case .preview: previewView.transition(.opacity)
                case .edit: editorView.transition(.opacity)
                case .split:
                    HStack(spacing: 0) {
                        editorView.background(Theme.surface)
                        previewView
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private var showsNotice: Bool { doc.conflict || doc.news != nil }

    /// How long a change stays pointed out while its lines are on screen: time to notice it from
    /// the chat beside it, and then read it.
    private static let seenAfter: Duration = .seconds(30)

    /// The change someone is looking at: its lines on screen, in the window in front, and nothing
    /// open over it or pointing at its notice. A change further down waits until it's scrolled to.
    private var seenNews: RemoteDocument.News? {
        guard let news = doc.news, scenePhase == .active, !showsChange, !noticeHeld, !doc.conflict else { return nil }
        guard case .changed(let change) = news else { return news }
        let inView = switch mode {
        case .preview: !changedInView.isEmpty
        case .edit, .split: !changedInView.isEmpty || marks.contains { $0.kind == .change && editor.frames[$0.id] != nil }
        }
        // A web page and code being edited have no tints, and lines only taken out leave nothing to look at.
        let tinted = doc.isMarkdown || (mode == .preview && !doc.isHTML)
        return inView || !tinted || change.added == 0 ? news : nil
    }

    private var notice: some View { FileNotice(doc: doc, changedBy: changedBy, held: $noticeHeld) { showsChange = true } }

    private var editorView: some View {
        SourceEditor(text: $doc.text, fileName: doc.name, proseSize: doc.isMarkdown ? Self.baseSize : nil,
                     focusLine: editLine, findRequest: findRequest, editor: doc.isMarkdown ? editor : nil, noticeInset: showsNotice ? FileNotice.height + FileNotice.gap : 0,
                     menuItems: { selectionItems($0, text: doc.text) })
            #if os(iOS)
            // The text runs under the bars and the home indicator, as the preview's does.
            .ignoresSafeArea(.container, edges: .vertical)
            #endif
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { if doc.isMarkdown { EditorTints(editor: editor, marks: marks) } }
            .overlay { if doc.isMarkdown { EditorLockMarks(editor: editor, marks: marks, unlock: unlock) } }
            .focusedSceneValue(doc.isMarkdown ? editor : nil)
            .overlay(alignment: .top) {
                if FileNotice.edge == .top { notice.padding(.top, FileNotice.gap).padding(.horizontal, Space.m) }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: FileNotice.gap) {
                    if FileNotice.edge == .bottom { notice }
                    if doc.isMarkdown, FormatBar.isUsed { FormatBar(editor: editor) }
                }
                .padding(FormatBar.margin)
            }
    }

    /// The menu of lines selected in the editor: quote them to the chat, and lock or unlock them.
    private func selectionItems(_ lines: ClosedRange<Int>, text: String) -> [TextMenuItem] {
        guard let chat else { return [] }
        let source = text.components(separatedBy: "\n")
        let words = source[(lines.lowerBound - 1)..<min(lines.upperBound, source.count)].joined(separator: "\n")
        guard !words.allSatisfy(\.isWhitespace) else { return [] }
        return [TextMenuItem(title: "Quote in Reply", symbol: "text.quote") { quote(words, lines: lines, to: chat) }]
            + lockItems(lines, text: text).map { TextMenuItem(title: $0.title, symbol: $0.symbol, action: $0.action) }
    }

    /// Lines of the file quoted in the chat's composer, with where they're from.
    private func quote(_ words: String, lines: ClosedRange<Int>, to chat: Conversation) {
        let root = chat.workingFolder ?? chat.session.path
        let name = LineLocks.relative(doc.path, in: root) ?? doc.path
        let place = lines.count == 1 ? "line \(lines.lowerBound)" : "lines \(lines.lowerBound) to \(lines.upperBound)"
        chat.replyWith = ReplyMaterial(kind: .quote("\(name), \(place):\n\n\(words)"))
        Haptics.success()
        flash("Quoted in \(chat.agent.shortName)")
    }

    @ViewBuilder private var previewView: some View {
        if doc.isMarkdown {
            markdownView
        } else if doc.isHTML {
            HTMLPreview(html: preview, path: doc.path, host: doc.host, version: doc.version)
        } else {
            CodeView(text: preview, fileName: doc.name, wrap: wrapLines,
                     fontSize: presenting ? Self.presenterSize - 6 : CodeView.fontSize,
                     onEditLine: presenting ? nil : { edit(at: $0) },
                     changed: presenting ? [] : doc.newChange?.lines(in: preview) ?? [],
                     onChangedInView: { line, visible in
                         if visible { changedInView.insert(line) } else { changedInView.remove(line) }
                     },
                     goTo: codeLine)
                #if os(macOS)
                .scrollTopFade()
                #endif
        }
    }

    private static let selectionSpace = "markdown.selection"

    private var fileStem: String {
        let stem = ((doc.name as NSString).deletingPathExtension)
            .replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
        return stem.isEmpty ? "document" : stem
    }

    private var markdownBaseURL: URL {
        URL(fileURLWithPath: (doc.path as NSString).deletingLastPathComponent, isDirectory: true)
    }

    /// What a block's background says about it.
    private enum BlockTint: Equatable {
        case chosen, changed, locked(String)

        var color: Color {
            switch self {
            case .chosen: Theme.accent.opacity(0.08)
            case .changed: Theme.Diff.addedLine
            case .locked: Theme.fill.opacity(0.55)
            }
        }
    }

    private var markdownView: some View {
        let (properties, body) = FrontMatter.split(preview)
        let bodyStart = preview.components(separatedBy: "\n").count - body.components(separatedBy: "\n").count + 1
        let blocks = MarkdownBlocks.split(body, firstLine: bodyStart)
        let base = markdownBaseURL
        let selecting = selection.isActive && !presenting
        let locks = locks(in: preview)
        let changed = presenting ? [] : doc.newChange?.lines(in: preview) ?? []
        let tints = blocks.map { block -> BlockTint? in
            let lines = block.line...max(block.line, block.endLine)
            if selecting, selection.selected.contains(block.id) { return .chosen }
            if changed.contains(where: { $0.overlaps(lines) }) { return .changed }
            return locks.first { $0.overlaps(lines.lowerBound, lines.upperBound) }.map { .locked($0.id) }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !properties.isEmpty { FrontMatterView(properties: properties) }
                // A view per block, so each can open the editor at its line or be selected for export.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                        let tint = tints[index]
                        let isChosen = tint == .chosen, isChanged = tint == .changed
                        // Neighbors with the same tint share one.
                        let joinsAbove = tint != nil && index > 0 && tints[index - 1] == tint
                        let joinsBelow = tint != nil && index < blocks.count - 1 && tints[index + 1] == tint
                        let blockLines = block.line...max(block.line, block.endLine)
                        let blockLock = locks.first { $0.overlaps(blockLines.lowerBound, blockLines.upperBound) }
                        let topPad = index == 0 ? 0 : max(Self.topMargin(block, size: bodySize) - Self.bottomMargin(blocks[index - 1], size: bodySize), 0)
                        let bottomPad = index == blocks.count - 1 ? 0 : Self.bottomMargin(block, size: bodySize)
                        HStack(alignment: .top, spacing: Space.m) {
                            if selecting {
                                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isChosen ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                                    .padding(.top, 2)
                                    .transition(.opacity.combined(with: .scale(scale: 0.75)))
                            }
                            Markdown(MarkdownDepth.bounded(Self.stripHTML(block.text)), baseURL: base)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .environment(\.selectMarkdownBlock, (presenting || selecting) ? nil : {
                                    withAnimation(Motion.quick) { selection.begin(with: block.id) }
                                })
                                .allowsHitTesting(!selecting)
                        }
                        .padding(.top, topPad)
                        .padding(.bottom, bottomPad)
                        .background {
                            if let tint {
                                UnevenRoundedRectangle(topLeadingRadius: joinsAbove ? 0 : Radius.xs,
                                                       bottomLeadingRadius: joinsBelow ? 0 : Radius.xs,
                                                       bottomTrailingRadius: joinsBelow ? 0 : Radius.xs,
                                                       topTrailingRadius: joinsAbove ? 0 : Radius.xs, style: .continuous)
                                    .fill(tint.color)
                                    .padding(.horizontal, -Space.s)
                                    .padding(.top, joinsAbove ? 0 : topPad - Space.xs)
                                    .padding(.bottom, joinsBelow ? 0 : bottomPad - Space.xs)
                                    // A little of it is enough: a long table never shows half.
                                    .onScrollVisibilityChange(threshold: 0.05) { visible in
                                        if visible, isChanged { changedInView.insert(block.id) } else { changedInView.remove(block.id) }
                                    }
                                    .onDisappear { changedInView.remove(block.id) }
                                    // A view of its own for a change, so it's told of a block in sight already.
                                    .id(isChanged)
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            if let blockLock, !selecting, !presenting, !joinsAbove || isChanged {
                                LockMark(lock: blockLock) { unlock(blockLock) }
                                    .offset(x: -Space.s - LockMark.width, y: topPad + 3)
                            }
                        }
                        .menu(enabled: !presenting && !selecting) {
                            blockMenuItems(block: block, index: index, blocks: blocks, body: body, properties: properties)
                        } preview: {
                            MessageMenuPreview(maxWidth: isRegularWidth ? 480 : 340, maxHeight: 300,
                                               background: Theme.document, padding: Space.l) {
                                Markdown(MarkdownDepth.bounded(Self.stripHTML(block.text)), baseURL: base)
                                    .markdownImageProvider(RemoteImageProvider(host: doc.host))
                                    .markdownTheme(.swarm)
                                    .markdownCodeSyntaxHighlighter(.swarm)
                            }
                        }
                        #if os(iOS)
                        .overlay {
                            if selecting {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(Motion.quick) {
                                            selection.toggle(block.id, in: blocks, extendingRange: false)
                                        }
                                    }
                            }
                        }
                        #endif
                        .onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
                            let r = proxy.frame(in: .named(Self.selectionSpace))
                            return r.minY...r.maxY
                        } action: { range in
                            drag.frames[block.id] = range
                        }
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.frame(in: .named(KeyScrolling.space)).minY
                        } action: { top in
                            place.tops[block.line] = top + topPad
                            if presenting, block.heading != nil { headingTops[block.line] = top }
                        }
                    }
                }
                .coordinateSpace(name: Self.selectionSpace)
                .overlay(alignment: .leading) {
                    if selecting {
                        #if os(macOS)
                        Color.clear
                            .padding(.horizontal, -Space.gutter)
                            .contentShape(Rectangle())
                            .gesture(selectionDragGesture(blocks: blocks, minimumDistance: 0))
                        #else
                        Color.clear
                            .frame(width: 44)
                            .contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .named(Self.selectionSpace)) { location in
                                guard let hit = drag.blockID(at: location.y, in: blocks, clamped: false) else { return }
                                withAnimation(Motion.quick) {
                                    selection.toggle(hit, in: blocks, extendingRange: false)
                                }
                            }
                            .gesture(selectionDragGesture(blocks: blocks, minimumDistance: 6))
                        #endif
                    }
                }
                .onChange(of: selecting) { _, active in
                    if !active { drag.reset() }
                }
                .onChange(of: selectionDragActive) { wasActive, active in
                    if wasActive && !active { drag.reset() }
                }
                .markdownImageProvider(RemoteImageProvider(host: doc.host, onOpen: selecting ? nil : { previewImage = $0 }))
                .markdownTheme(presenting ? .presenter : .swarm)
                .environment(\.markdownSource, preview)
                .markdownCodeSyntaxHighlighter(.swarm)
                .textSelection(.enabled).selectableTextTint()
            }
                .frame(maxWidth: Space.readable * bodySize / Self.baseSize, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
                .environment(\.markdownColumnWidth, columnWidth)
                .padding(.horizontal, Space.gutter)
                .padding(.top, Space.l)
                .padding(.bottom, selecting ? Space.xxl + 56 : Space.xxl)
                .frame(maxWidth: .infinity)
                .coordinateSpace(.named(KeyScrolling.space))
        }
        .overlay(alignment: .bottom) {
            if selecting {
                MarkdownSelectionBar(
                    blocks: blocks,
                    selection: selection,
                    fileStem: fileStem,
                    baseURL: base,
                    host: doc.host,
                    textSize: bodySize
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let copiedLabel {
                Text(copiedLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, Space.l)
                    .frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, Space.l)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.quick, value: selecting)
        .animation(Motion.quick, value: copiedLabel)
        .refreshable { await doc.reload() }
        .onChange(of: blocks.map(\.line)) { _, lines in place.tops = place.tops.filter { lines.contains($0.key) } }
        .keyScrolling(stops: presenting ? Array(headingTops.values) : nil, place: place)
        #if os(macOS)
        .scrollTopFade()
        #endif
        .background(Theme.document)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == nil || url.isFileURL {
                onOpenLink(url.isFileURL ? url.path : url.relativeString)
                return .handled
            }
            return url.isSafeToOpenExternally ? .systemAction : .discarded
        })
        #if os(iOS)
        .fullScreenCover(item: $previewImage) { item in
            MarkdownImagePreview(
                initial: item,
                allPaths: MarkdownExport.imagePaths(in: preview, baseURL: base),
                host: doc.host
            ) { previewImage = nil }
        }
        #else
        .sheet(item: $previewImage) { item in
            MarkdownImagePreview(
                initial: item,
                allPaths: MarkdownExport.imagePaths(in: preview, baseURL: base),
                host: doc.host
            ) { previewImage = nil }
            .fileSheet()
        }
        #endif
    }

    /// The locks on this file, placed on their text as it reads now.
    private func locks(in text: String) -> [LineLock] {
        lockBook?.locks(for: doc.path, text: text, saved: doc.savedText) ?? []
    }

    /// Lock or Unlock for lines, in a chat that keeps locks. A lock written into the file is
    /// taken off by removing its markers, so it has no Unlock.
    private func lockItems(_ lines: ClosedRange<Int>, text: String) -> [MenuAction] {
        guard let lockBook, LineLocks.relative(doc.path, in: lockBook.root) != nil else { return [] }
        if let lock = locks(in: text).first(where: { $0.overlaps(lines.lowerBound, lines.upperBound) }) {
            return lock.inline ? [] : [MenuAction("Unlock", symbol: "lock.open") { unlock(lock) }]
        }
        return [MenuAction("Lock", symbol: "lock") {
            Haptics.tap()
            Task {
                // The chat finds the lock's text in the saved file.
                await doc.saveNow()
                await lockBook.lock(path: doc.path, start: lines.lowerBound, end: lines.upperBound, text: text)
            }
        }]
    }

    private func unlock(_ lock: LineLock) {
        guard let lockBook, !lock.inline else { return }
        Haptics.tap()
        Task { await lockBook.unlock(lock) }
    }

    private func quoteItems(_ block: MarkdownBlock) -> [MenuAction] {
        guard let chat else { return [] }
        return [MenuAction("Quote in Reply", symbol: "text.quote") {
            let end = max(block.line, block.endLine)
            quote(preview.components(separatedBy: "\n")[(block.line - 1)..<end].joined(separator: "\n"), lines: block.line...end, to: chat)
        }]
    }

    private func blockMenuItems(
        block: MarkdownBlock,
        index: Int,
        blocks: [MarkdownBlock],
        body: String,
        properties: [FrontMatter.Property]
    ) -> [MenuAction] {
        let sectionMarkdown = Self.section(around: index, in: blocks, source: preview)
        let stem = fileStem
        let copyAs: [MenuAction] = [
            MenuAction("Plain Text", symbol: "doc.plaintext") {
                Pasteboard.string = MessageCopy.plainText(sectionMarkdown)
                Haptics.success()
                flash("Copied plain text")
            },
            MenuAction("Markdown", symbol: "text.document") {
                Pasteboard.string = sectionMarkdown
                Haptics.success()
                flash("Copied Markdown")
            },
            MenuAction("Image", symbol: "photo") {
                copyMarkdownAsImage(sectionMarkdown)
            },
        ]
        let share: [MenuAction] = [
            MenuAction("Image…", symbol: "photo") {
                shareMarkdownAsImage(sectionMarkdown)
            },
            MenuAction("Markdown…", symbol: "text.document") {
                Haptics.tap()
                ThreadExport.export(Data(sectionMarkdown.utf8), suggestedName: "\(stem).md", contentType: .plainText)
            },
        ]
        return [
            MenuAction("Edit", symbol: "pencil") { edit(at: block.line) },
        ] + quoteItems(block) + lockItems(block.line...max(block.line, block.endLine), text: preview) + [
            MenuAction("Copy Section", symbol: "doc.on.doc") {
                Pasteboard.setMarkdownRichText(sectionMarkdown)
                Haptics.success()
                flash("Copied section")
            },
            MenuAction("Copy As", symbol: "square.on.square", children: copyAs),
            MenuAction("Share", symbol: "square.and.arrow.up", children: share),
            MenuAction("Select…", symbol: "checkmark.circle") {
                withAnimation(Motion.quick) { selection.begin(with: block.id) }
            },
        ]
    }

    private func selectionDragGesture(blocks: [MarkdownBlock], minimumDistance: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .named(Self.selectionSpace))
            .updating($selectionDragActive) { _, active, _ in active = true }
            .onChanged { value in
                if drag.startID == nil {
                    guard let hit = drag.blockID(at: value.startLocation.y, in: blocks, clamped: false) else { return }
                    #if os(macOS)
                    let extend = NSEvent.modifierFlags.contains(.shift)
                    #else
                    let extend = false
                    #endif
                    drag.snapshot = selection.selected
                    if extend, let anchor = selection.anchorID {
                        drag.startID = anchor
                        drag.adding = true
                        drag.lastHoverID = hit
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: anchor, to: hit, in: blocks, base: drag.snapshot, adding: true)
                        }
                    } else {
                        drag.startID = hit
                        drag.adding = !selection.selected.contains(hit)
                        drag.lastHoverID = hit
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: hit, to: hit, in: blocks, base: drag.snapshot, adding: drag.adding)
                        }
                    }
                    if let current = drag.blockID(at: value.location.y, in: blocks, clamped: true),
                       current != drag.lastHoverID, let start = drag.startID {
                        drag.lastHoverID = current
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: start, to: current, in: blocks, base: drag.snapshot, adding: drag.adding)
                        }
                    }
                    return
                }
                guard let start = drag.startID,
                      let hover = drag.blockID(at: value.location.y, in: blocks, clamped: true),
                      hover != drag.lastHoverID else { return }
                drag.lastHoverID = hover
                withAnimation(Motion.quick) {
                    selection.applyDrag(from: start, to: hover, in: blocks, base: drag.snapshot, adding: drag.adding)
                }
            }
            .onEnded { _ in
                if let end = drag.lastHoverID ?? drag.startID {
                    selection.anchorID = end
                }
                drag.reset()
            }
    }

    private func copyMarkdownAsImage(_ markdown: String, frontMatter: [FrontMatter.Property] = []) {
        let base = markdownBaseURL
        let host = doc.host
        let size = bodySize
        let scheme = colorScheme
        Task {
            guard let png = await MarkdownExport.renderPNG(
                markdown: markdown,
                frontMatter: frontMatter,
                baseURL: base,
                host: host,
                textSize: size,
                colorScheme: scheme
            ) else { return }
            Pasteboard.setImage(png, ext: "png")
            Haptics.success()
            flash("Copied image")
        }
    }

    private func copyDocumentAsImage() {
        let (properties, body) = FrontMatter.split(preview)
        copyMarkdownAsImage(body, frontMatter: properties)
    }

    private func shareMarkdownAsImage(_ markdown: String, frontMatter: [FrontMatter.Property] = []) {
        let base = markdownBaseURL
        let host = doc.host
        let size = bodySize
        let scheme = colorScheme
        let stem = fileStem
        Task {
            guard let png = await MarkdownExport.renderPNG(
                markdown: markdown,
                frontMatter: frontMatter,
                baseURL: base,
                host: host,
                textSize: size,
                colorScheme: scheme
            ) else { return }
            Haptics.tap()
            ThreadExport.export(png, suggestedName: "\(stem).png", contentType: .png)
        }
    }

    private func exportDocumentAsImage() {
        let (properties, body) = FrontMatter.split(preview)
        shareMarkdownAsImage(body, frontMatter: properties)
    }

    private func flash(_ message: String) {
        copiedLabel = message
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copiedLabel == message { copiedLabel = nil }
        }
    }

    /// The source from the heading over a block to the next heading at its level or above;
    /// the start of the file to the first heading when there's none above.
    static func section(around index: Int, in blocks: [MarkdownBlock], source: String) -> String {
        let lines = source.components(separatedBy: "\n")
        let head = blocks[...index].lastIndex { $0.heading != nil }
        let level = head.flatMap { blocks[$0].heading } ?? 7
        let start = head.map { blocks[$0].line } ?? (blocks.first?.line ?? 1)
        let end = blocks[(index + 1)...].first { ($0.heading ?? 7) <= level }?.line ?? lines.count + 1
        let from = max(start - 1, 0), to = min(max(end - 1, from), lines.count)
        return lines[from..<to].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func edit(at line: Int) {
        editLine = line
        withAnimation(Motion.quick) { if mode == .preview { mode = .edit } }
    }

    #if os(macOS)
    private static let baseSize: CGFloat = 14
    #else
    private static let baseSize: CGFloat = 16
    #endif
    private var bodySize: CGFloat { presenting ? Self.presenterSize : Self.baseSize }

    /// The theme's margins, in points: each block is its own view, and a view drops its
    /// first block's top margin and its last block's bottom one.
    private static func topMargin(_ block: MarkdownBlock, size bodySize: CGFloat) -> CGFloat {
        let ems: [CGFloat] = [1.9 * 1.6, 2.1 * 1.3, 1.8 * 1.1, 1.6, 1.1 * 0.9, 1 * 0.85]
        return block.heading.map { ems[$0 - 1] * bodySize } ?? 0
    }

    private static func bottomMargin(_ block: MarkdownBlock, size bodySize: CGFloat) -> CGFloat {
        let ems: [CGFloat] = [0.75 * 1.6, 0.65 * 1.3, 0.55 * 1.1, 0.45, 0.25 * 0.9, 0.25 * 0.85]
        return (block.heading.map { ems[$0 - 1] } ?? 1.3) * bodySize
    }

    /// Strips HTML outside fenced code, since MarkdownUI shows it literally: <img> becomes
    /// a markdown image, other tags drop, and the blank runs they leave collapse to one.
    nonisolated static func stripHTML(_ md: String) -> String {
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
    nonisolated static func imagesAsMarkdown(_ md: String) -> String {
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

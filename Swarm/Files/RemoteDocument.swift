import SwiftUI
import Observation

/// An open file: the text being edited, what's on disk, and whether they differ.
@MainActor
@Observable
final class RemoteDocument: Identifiable {
    let id = UUID()
    let host: Host
    let path: String
    var text: String = "" {
        didSet { if savesItself, text != oldValue { scheduleSave() } }
    }
    private(set) var savedText: String = ""
    /// The bytes of a non-text file.
    private(set) var data: Data?
    /// `data` decoded once, since views read it on every render.
    @ObservationIgnored private var decodedImage: PlatformImage??
    var image: PlatformImage? {
        if let decodedImage { return decodedImage }
        let image = data.flatMap(PlatformImage.init(data:))
        if data != nil { decodedImage = .some(image) }
        return image
    }
    private(set) var loading = true
    private(set) var saving = false
    var error: String?
    /// The file changed on the host since it was opened.
    var conflict = false
    private var diskModified: Date?
    /// The file's size on the host as last read or written: a write within the same second as
    /// the last keeps its modification time, but rarely its size.
    private var diskSize: UInt64?
    /// Counts the times the host's version came in, for views that build from it, such as a model.
    private(set) var version = 0
    /// A host version that clashed with unsaved edits, so it isn't merged again on every check.
    private var clashed: Date?
    /// What last changed the file on the host while it was open here, such as a chat's edit,
    /// which can be undone.
    private(set) var hostChange: HostChange? {
        didSet {
            changeSeen = false
            undoneChange = nil
        }
    }
    /// The change just taken back out, which Redo puts back.
    private(set) var undoneChange: HostChange?
    /// The change was looked at or put away: it no longer shows in the text.
    private(set) var changeSeen = false
    /// The change to point out, until it's been seen.
    var newChange: HostChange? { changeSeen ? nil : hostChange }
    /// What the pane says about the file for a moment.
    var news: News? { newChange.map(News.changed) ?? undoneChange.map(News.undone) }

    /// A line to bring into view, until a pane has.
    var goTo: Int?
    /// The step the file was opened from, until its change is found in the text.
    @ObservationIgnored private var openedFrom: (edits: [ToolCall.Change], agent: String)?

    enum News: Equatable {
        case changed(HostChange), undone(HostChange)
    }
    /// Told of each save, with the text before and after, by what keeps something about the file
    /// in step, such as a chat's locks.
    @ObservationIgnored var onSave: ((_ before: String, _ after: String) -> Void)?
    /// Waits for a pause in the typing before saving.
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    /// When the oldest edit not saved yet was made, so long typing without a pause is saved too.
    @ObservationIgnored private var unsavedSince: Date?

    var name: String { (path as NSString).lastPathComponent }
    var isDirty: Bool { text != savedText }
    let kind: FileKind
    var isMarkdown: Bool { kind == .markdown }
    /// Writing saves itself as it's typed. Code waits for Save, so a half-typed line doesn't
    /// reach a server or an agent that reads the file.
    var savesItself: Bool { isMarkdown || ["txt", "text"].contains((name as NSString).pathExtension.lowercased()) }

    var isHTML: Bool { ["html", "htm"].contains((name as NSString).pathExtension.lowercased()) }

    /// Shown rendered, with the source a toggle away.
    var rendersPreview: Bool { isMarkdown || isHTML }
    var isImage: Bool { kind == .image }
    var isPDF: Bool { kind == .pdf }
    var isModel: Bool { kind == .model }
    var isSCAD: Bool { kind == .scad }
    /// Neither text nor drawable: fetched as bytes to open in another app or share.
    var isBinary: Bool { kind == .binary }

    /// The open copy of a file, so every pane and window showing it shares its edits.
    static func shared(host: Host, path: String) -> RemoteDocument {
        let key = host.name + ":" + (path as NSString).standardizingPath
        if let doc = open[key]?.doc { return doc }
        open = open.filter { $0.value.doc != nil }
        let doc = RemoteDocument(host: host, path: path)
        open[key] = Weak(doc: doc)
        return doc
    }

    private struct Weak { weak var doc: RemoteDocument? }
    private static var open: [String: Weak] = [:]

    private init(host: Host, path: String) {
        self.host = host
        self.path = path
        kind = FileKind(name: (path as NSString).lastPathComponent)
    }

    /// Notes the file's state on the host without reading it, for a file a view reads in its
    /// own way, such as a 3MF unzipped on the host, so `refresh` can tell when it changes.
    func watch() async {
        guard let stamp = try? await RemoteFiles.stamp(path, on: host) else { return }
        diskModified = stamp.modified
        diskSize = stamp.size
        loading = false
    }

    /// Reloads the file from the host, bumping `version` even when its own bytes are unchanged
    /// so views that load linked resources (HTML pages, 3MF models, videos) refresh too.
    func reload() async {
        // Unsaved edits are merged with the host's version, not thrown away.
        if isDirty { return await refresh() }
        if kind == .video || (name as NSString).pathExtension.lowercased() == "3mf" {
            await watch()
            version += 1
            return
        }
        await load()
    }

    func load() async {
        loading = true
        defer { loading = false }
        do {
            if isImage || isPDF || isModel || isBinary {
                let bytes = try await RemoteFiles.readData(path, on: host)
                data = bytes
                diskModified = try? await RemoteFiles.modified(path, on: host)
                diskSize = UInt64(bytes.count)
                decodedImage = nil
                error = nil
                version += 1
                return
            }
            let (contents, mod) = try await RemoteFiles.read(path, on: host)
            savedText = contents
            text = contents
            hostChange = nil
            pointOutStep()
            clashed = nil
            diskModified = mod
            diskSize = UInt64(contents.utf8.count)
            error = nil
            conflict = false
            version += 1
        } catch {
            self.error = RemoteFiles.describe(error, path: path, host: host)
        }
    }

    /// Saves. A change made on the host meanwhile is merged in first; when both changed the same
    /// lines it sets `conflict` instead, and `force` overwrites the host's.
    func save(force: Bool = false) async {
        guard isDirty || force, !saving else { return }
        pendingSave?.cancel()
        saving = true
        defer { saving = false }
        do {
            if !force {
                // Not knowing what's on the host stops the save, rather than writing over it.
                try await pull()
                guard clashed == nil else {
                    conflict = true
                    return
                }
                guard isDirty else { return }
            }
            let snapshot = text
            let modified = try await RemoteFiles.write(snapshot, to: path, on: host)
            diskModified = modified
            diskSize = UInt64(snapshot.utf8.count)
            let before = savedText
            savedText = snapshot
            onSave?(before, snapshot)
            clashed = nil
            conflict = false
            unsavedSince = text == snapshot ? nil : .now
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        // Typed while it saved, or a save that failed: goes with the next one.
        if savesItself, isDirty { scheduleSave(after: error == nil ? .seconds(1) : .seconds(10)) }
    }

    /// Saves a second after the typing pauses, and at least every ten while it doesn't. The task
    /// keeps the document, so a file closed right after an edit is still saved.
    private func scheduleSave(after delay: Duration = .seconds(1)) {
        pendingSave?.cancel()
        guard isDirty else { unsavedSince = nil; return }
        guard !conflict else { return }
        let since = unsavedSince ?? .now
        unsavedSince = since
        let wait = Date.now.timeIntervalSince(since) > 10 && error == nil ? .zero : delay
        pendingSave = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            // On its own, so typing on doesn't cancel a write halfway.
            Task { await self.save() }
        }
    }

    /// Saves now what was waiting, when the app leaves the screen or the file closes.
    func saveNow() async {
        guard savesItself, isDirty, !conflict else { return }
        await save()
    }

    /// Settles a conflict with the host's version, dropping the edits made here.
    func takeTheirs() async {
        pendingSave?.cancel()
        clashed = nil
        await load()
    }

    /// Picks up a change made on the host. Unsaved edits stay: the host's changes are merged
    /// in line by line, unless both changed the same lines; then saving asks which to keep.
    func refresh() async {
        guard !loading, !saving else { return }
        try? await pull()
    }

    private func pull() async throws {
        guard let known = diskModified else { return }
        let stamp = try await RemoteFiles.stamp(path, on: host)
        guard let current = stamp.modified,
              stamp.differs(from: FileStamp(modified: known, size: diskSize)), current != clashed else { return }
        if kind != .markdown, kind != .text, kind != .scad {
            // Read by its view in its own way: noted, and the view reads it again.
            guard data != nil else {
                diskModified = current
                diskSize = stamp.size
                version += 1
                return
            }
            guard let new = try? await RemoteFiles.readData(path, on: host), diskModified == known else { return }
            data = new
            decodedImage = nil
            diskModified = current
            diskSize = UInt64(new.count)
            version += 1
            return
        }
        let (theirs, modified) = try await RemoteFiles.read(path, on: host)
        guard diskModified == known else { return }
        diskSize = UInt64(theirs.utf8.count)
        guard theirs != savedText else {
            diskModified = modified
            return
        }
        guard let merged = TextMerge.merge(base: savedText, ours: text, theirs: theirs) else {
            clashed = current
            return
        }
        // Several edits in a row, as in one reply, are one change to undo, until it's been seen.
        let before = newChange.flatMap { $0.after == savedText && $0.by == nil ? $0.before : nil } ?? savedText
        hostChange = before == theirs ? nil : HostChange(before: before, after: theirs)
        savedText = theirs
        text = merged
        diskModified = modified
        clashed = nil
        conflict = false
        version += 1
    }

    // MARK: The host's change

    /// Points out what a chat's step changed, as the file is opened from it: once it has loaded,
    /// or in its newest version when it was open already.
    func pointOut(_ edits: [ToolCall.Change], by agent: String) async {
        openedFrom = (edits, agent)
        guard diskModified != nil, !loading else { return }
        await refresh()
        pointOutStep()
    }

    private func pointOutStep() {
        guard let step = openedFrom else { return }
        openedFrom = nil
        guard let change = StepChange.find(step.edits, in: savedText, by: step.agent) else { return }
        hostChange = change
        goTo = change.firstLine(in: text)
    }

    /// Takes the host's change back out, keeping what was typed since; false when that changed
    /// the same lines.
    @discardableResult
    func undoHostChange() async -> Bool {
        guard takeOut() else { return false }
        await save()
        return true
    }

    func takeOut() -> Bool {
        guard let change = hostChange,
              let undone = TextMerge.merge(base: change.after, ours: text, theirs: change.before) else { return false }
        hostChange = nil
        undoneChange = change
        text = undone
        version += 1
        return true
    }

    /// Puts back a change that was undone; false when what was typed since changed the same lines.
    @discardableResult
    func redoHostChange() async -> Bool {
        guard putBack() else { return false }
        await save()
        return true
    }

    func putBack() -> Bool {
        guard let change = undoneChange,
              let redone = TextMerge.merge(base: change.before, ours: text, theirs: change.after) else { return false }
        hostChange = change
        text = redone
        version += 1
        return true
    }

    /// Stops pointing the change out. It can still be undone.
    func markNewsSeen() {
        changeSeen = true
        undoneChange = nil
    }

    /// Puts another text in place of the file's, and saves it.
    func replace(with new: String) async {
        hostChange = nil
        text = new
        version += 1
        await save()
    }

    #if DEBUG
    /// The file as if it had been read, for tests.
    func demoLoaded(_ contents: String) {
        savedText = contents
        text = contents
        diskModified = .now
        loading = false
    }

    /// The demo's chat editing the open file.
    func demoHostChange(_ edit: (String) -> String) {
        let before = text, after = edit(text)
        guard before != after else { return }
        hostChange = HostChange(before: before, after: after)
        savedText = after
        text = after
        version += 1
    }
    #endif
}

/// What changed a file on the host while it was open: the text before and after.
struct HostChange: Equatable, Sendable {
    let before: String
    let after: String

    /// How many lines it put in and took out, counted once: views read them as they draw.
    let added: Int, removed: Int
    /// The agent whose step it was, for a file opened from one.
    let by: String?
    /// False when only some of a step's lines are left.
    let canUndo: Bool

    init(before: String, after: String, by: String? = nil, canUndo: Bool = true) {
        self.before = before
        self.after = after
        self.by = by
        self.canUndo = canUndo
        let diff = after.components(separatedBy: "\n").difference(from: before.components(separatedBy: "\n"))
        added = diff.insertions.count
        removed = diff.removals.count
    }

    /// "Claude changed 3 lines", or "3 lines changed on studio" when it wasn't the chat's doing.
    func summary(by who: String?, on host: String) -> String {
        let n = max(added, removed)
        let verb = removed == 0 ? "added" : added == 0 ? "removed" : "changed"
        let lines = "\(n) \(n == 1 ? "line" : "lines")"
        return (by ?? who).map { "\($0) \(verb) \(lines)" } ?? "\(lines) \(verb) on \(host)"
    }

    /// The line (from 1) of `text` to look at: the first it put there, or where the first it took out was.
    func firstLine(in text: String) -> Int {
        if let line = lines(in: text).first?.lowerBound { return line }
        let first = TextMerge.changes(from: after.components(separatedBy: "\n"), to: before.components(separatedBy: "\n")).first
        return (first?.start ?? 0) + 1
    }

    /// The lines (from 1) of `text` that the change put there, as runs. Blank lines alone don't count.
    func lines(in text: String) -> [ClosedRange<Int>] {
        let old = before.components(separatedBy: "\n"), now = text.components(separatedBy: "\n")
        let theirs = Set(after.components(separatedBy: "\n").difference(from: old).added.map(\.text))
        var runs: [ClosedRange<Int>] = []
        let added = now.difference(from: old).added.filter { theirs.contains($0.text) }.map(\.line).sorted()
        for line in added {
            if let last = runs.last, last.upperBound == line - 1 { runs[runs.count - 1] = last.lowerBound...line }
            else { runs.append(line...line) }
        }
        return runs.filter { $0.contains { !now[$0 - 1].allSatisfy(\.isWhitespace) } }
    }
}

private extension CollectionDifference<String> {
    /// The lines put in, numbered from 1.
    var added: [(line: Int, text: String)] {
        compactMap { if case .insert(let offset, let element, _) = $0 { (offset + 1, element) } else { nil } }
    }
}

extension RemoteDocument: @MainActor Hashable {
    static func == (a: RemoteDocument, b: RemoteDocument) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension View {
    /// Checks the host for a newer version every 2s while the app is active. The task restarts
    /// on scene phase changes, which the loop can't observe.
    func reloadsFromHost(_ doc: RemoteDocument) -> some View {
        modifier(ReloadsFromHost(doc: doc))
    }
}

private struct ReloadsFromHost: ViewModifier {
    let doc: RemoteDocument
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .background {
                Button("Reload") { Task { await doc.reload() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .task(id: "\(doc.id) \(scenePhase)") {
                guard scenePhase == .active else {
                    #if os(macOS)
                    await doc.saveNow()
                    #else
                    // Finishes in the background time iOS gives an app that asks for it.
                    ProcessInfo.processInfo.performExpiringActivity(withReason: "Save \(doc.name)") { expired in
                        guard !expired else { return }
                        let done = DispatchSemaphore(value: 0)
                        Task { @MainActor in await doc.saveNow(); done.signal() }
                        _ = done.wait(timeout: .now() + 20)
                    }
                    #endif
                    return
                }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    await doc.refresh()
                }
            }
    }
}

import SwiftUI
import Observation

/// An open file: the text being edited, what's on disk, and whether they differ.
@MainActor
@Observable
final class RemoteDocument: Identifiable {
    let id = UUID()
    let host: Host
    let path: String
    var text: String = ""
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

    var name: String { (path as NSString).lastPathComponent }
    var isDirty: Bool { text != savedText }
    let kind: FileKind
    var isMarkdown: Bool { kind == .markdown }

    var isHTML: Bool { ["html", "htm"].contains((name as NSString).pathExtension.lowercased()) }

    /// Shown rendered, with the source a toggle away.
    var rendersPreview: Bool { isMarkdown || isHTML }
    var isImage: Bool { kind == .image }
    var isPDF: Bool { kind == .pdf }
    var isModel: Bool { kind == .model }
    var isSCAD: Bool { kind == .scad }
    /// Neither text nor drawable: fetched as bytes to open in another app or share.
    var isBinary: Bool { kind == .binary }

    init(host: Host, path: String) {
        self.host = host
        self.path = path
        kind = FileKind(name: (path as NSString).lastPathComponent)
    }

    func load() async {
        loading = true
        defer { loading = false }
        do {
            if isImage || isPDF || isModel || isBinary {
                data = try await RemoteFiles.readData(path, on: host)
                decodedImage = nil
                error = nil
                return
            }
            let (contents, mod) = try await RemoteFiles.read(path, on: host)
            text = contents
            savedText = contents
            diskModified = mod
            error = nil
            conflict = false
        } catch {
            self.error = RemoteFiles.describe(error, path: path, host: host)
        }
    }

    /// Saves, unless the file changed on the host; then sets `conflict`, and `force`
    /// overwrites.
    func save(force: Bool = false) async {
        guard isDirty || force else { return }
        saving = true
        defer { saving = false }
        do {
            if !force, let known = diskModified,
               let current = try await RemoteFiles.modified(path, on: host),
               current.timeIntervalSince(known) > 0.5 {
                conflict = true
                return
            }
            let snapshot = text
            diskModified = try await RemoteFiles.write(snapshot, to: path, on: host)
            savedText = snapshot
            conflict = false
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Picks up edits made on the host, as long as there's nothing unsaved here.
    func refreshIfUnchanged() async {
        guard !isImage, !isPDF, !isModel, !isDirty, !loading, let known = diskModified,
              let current = try? await RemoteFiles.modified(path, on: host),
              current.timeIntervalSince(known) > 0.5 else { return }
        await load()
    }
}

extension RemoteDocument: @MainActor Hashable {
    static func == (a: RemoteDocument, b: RemoteDocument) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

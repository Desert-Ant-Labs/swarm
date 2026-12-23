import Foundation
import Testing
@testable import Swarm

/// What happens to a file dropped on a chat, and what of it is copied to another machine.
struct FileDropTests {
    private func drop(_ name: String = "notes.md", folder: Bool = false, text: Bool = true, here: Bool = false,
                      ant: Bool = false, inside: Bool = false) -> FileDrop {
        .of(name: name, isFolder: folder, isText: text, onThisMac: here, takesFiles: ant, inFolder: inside,
            agent: ant ? "Desert Ant" : "Claude")
    }

    @Test func aFileOnThisMacGoesInAsItsPath() {
        #expect(drop(here: true) == .path)
        #expect(drop(folder: true, here: true) == .path)
        #expect(drop(here: true, ant: true, inside: true) == .path)
    }

    @Test func aFileForAnotherMachineIsAttached() {
        #expect(drop() == .attach)
        #expect(drop("report.pdf", text: false) == .attach)
        #expect(drop(folder: true) == .attach)
        #expect(drop(ant: true) == .attach)
    }

    /// Desert Ant's tools open only its folder, on this Mac too.
    @Test func desertAntGetsOnlyWhatItCanRead() {
        #expect(drop(here: true, ant: true) == .attach)
        #expect(drop("report.pdf", text: false, here: true, ant: true) == .refuse("Desert Ant reads text files and images, not report.pdf."))
        guard case .refuse = drop(folder: true, ant: true) else { Issue.record("took a folder"); return }
    }

    @Test func insideMeansUnderTheFolder() {
        #expect(FileDrop.isInside("/w/app/a.md", folder: "/w/app"))
        #expect(!FileDrop.isInside("/w/app2/a.md", folder: "/w/app"))
        #expect(!FileDrop.isInside("/w/app/a.md", folder: nil))
    }

    @Test func aFilesNameNeedsNoQuotes() {
        #expect(LocalUpload.safeName("Q3 report (final).pdf") == "Q3-report-final.pdf")
        #expect(LocalUpload.safeName("Über uns.md") == "Über-uns.md")
        #expect(LocalUpload.safeName("$(rm).sh") == "rm.sh")
        #expect(LocalUpload.safeName(".env") == ".env")
        #expect(LocalUpload.safeName("..") == "file")
        #expect(LocalUpload.safeName("???") == "file")
    }

    @Test func textIsToldFromOtherFiles() {
        #expect(LocalUpload.isText(Data("# Héllo".utf8)))
        #expect(LocalUpload.isText(Data("né".utf8).dropLast()))
        #expect(LocalUpload.isText(Data()))
        #expect(!LocalUpload.isText(Data("%PDF-1.7".utf8)))
        #expect(!LocalUpload.isText(Data([0x50, 0x4B, 3, 4, 0, 0])))
        #expect(!LocalUpload.isText(Data([0xFF, 0xFE, 0xFD, 0xFC, 0x41, 0x42])))
    }

    @Test func aFolderIsListedWithoutLinks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/My docs")
        defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }
        try fm.createDirectory(at: root.appendingPathComponent("a b/empty"), withIntermediateDirectories: true)
        try Data("one".utf8).write(to: root.appendingPathComponent("a b/one.md"))
        try Data("run".utf8).write(to: root.appendingPathComponent("run.sh"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("run.sh").path)
        try Data().write(to: root.appendingPathComponent(".DS_Store"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: URL(fileURLWithPath: "/etc"))

        let item = try LocalUpload(root)
        #expect(item.name == "My-docs")
        #expect(item.folders == ["My-docs", "My-docs/a b", "My-docs/a b/empty"])
        #expect(Set(item.files.map(\.path)) == ["My-docs/a b/one.md", "My-docs/run.sh"])
        #expect(item.files.first { $0.path.hasSuffix("run.sh") }?.runs == true)
        #expect(item.files.first { $0.path.hasSuffix("one.md") }?.runs == false)

        #expect(throws: LocalUpload.Failure.tooMany(1)) { try LocalUpload(root, maxFiles: 1) }
        #expect(throws: LocalUpload.Failure.tooLarge) { try LocalUpload(root, maxBytes: 4) }
        #expect(throws: LocalUpload.Failure.unreadable) { try LocalUpload(root.appendingPathComponent("gone")) }
    }

    @Test func aCopiedFileShowsByItsName() {
        let path = "/Users/me/.cache/swarm/files/c35a5acd/my_notes.md"
        let link = "[my_notes.md](swarm-file:\(path))"
        #expect(FileLinks.linkify(FileLinks.namingUploads("Read this \(path)")) == "Read this \(link)")
        #expect(FileLinks.namingUploads("/file \(path)") == link)
        #expect(FileLinks.namingUploads("Is it in \(path)?") == "Is it in \(link)?")
        #expect(FileLinks.namingUploads("In \(path)/sub/a.md") == "In \(path)/sub/a.md")
        #expect(FileLinks.namingUploads("See /w/a.md") == "See /w/a.md")
    }

    @Test func filesAloneAreNamedInTheMessage() {
        #expect(ComposerDraft.message("", paths: [], names: ["a.md", "b.md"]) == "a.md, b.md")
        #expect(ComposerDraft.message("Compare", paths: [], names: ["a.md"]) == "Compare")
        #expect(ComposerDraft.message("", paths: ["/i.png"], names: ["a.md"]) == "/i.png")
    }
}

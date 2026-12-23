import Foundation
import Testing
@testable import Swarm

/// Reading the CLI's edit history.
struct DesertAntHistoryTests {
    private let entries = """
    [{"id":"edit_1","relativePath":"notes.md","toolName":"workspace_write_file","summary":"created notes.md","existedBefore":false,"timestamp":"2026-12-23T06:50:00Z"},
     {"id":"edit_2","relativePath":"notes.md","toolName":"workspace_edit_file","summary":"edited notes.md (+1 line)","existedBefore":true,"timestamp":"2026-12-23T06:56:46Z"},
     {"id":"../x","relativePath":"notes.md","toolName":"workspace_edit_file","summary":"x","existedBefore":true},
     {"id":"edit_3","relativePath":"other.md","toolName":"workspace_edit_file","summary":"x","existedBefore":true},
     {"id":"restore_4","relativePath":"notes.md","toolName":"client_restore","summary":"restored notes.md","existedBefore":true}]
    """

    @Test func aFilesVersionsAreNewestFirst() {
        let versions = DesertAntHistory.versions(of: "notes.md", in: entries)
        #expect(versions.map(\.id) == ["restore_4", "edit_2"])
        #expect(versions[1].at == Date(timeIntervalSince1970: 1_798_009_006))
        #expect(DesertAntHistory.versions(of: "notes.md", in: #"{"schemaVersion":1,"entries":\#(entries)}"#) == versions)
        #expect(DesertAntHistory.versions(of: "notes.md", in: "").isEmpty)
    }

    @Test func aTextOfAnotherSizeIsNotTheVersion() {
        let version = FileVersion(id: "edit_1", summary: "", at: nil, bytes: 3)
        #expect(version.isWhole("é\n") && !version.isWhole("é"))
        #expect(FileVersion(id: "edit_1", summary: "", at: nil).isWhole("x"))
    }

    @Test func onlyAPlainNameIsAnID() {
        #expect(DesertAntHistory.isID("edit_C3C40329"))
        #expect(!DesertAntHistory.isID("") && !DesertAntHistory.isID("a/b") && !DesertAntHistory.isID("..") && !DesertAntHistory.isID("a\n"))
    }
}

/// Your own skills' names and files.
struct DesertAntSkillsTests {
    @Test func aNameIsWhatTheChatTakes() {
        #expect(DesertAntSkills.name(" /Release bullets ") == "release-bullets")
        #expect(DesertAntSkills.name("2fast") == nil && DesertAntSkills.name("") == nil && DesertAntSkills.name("a/b") == nil)
        #expect(DesertAntSkills.name(String(repeating: "a", count: 33)) == nil)
    }

    @Test func theListSaysWhoseEachIs() {
        let out = "project\t/w/.desertant/commands/release-bullets.md\nuser\t/h/.config/desertant/commands/Tone.md\nuser\t/h/.config/desertant/commands/not a name!.md\n"
        #expect(DesertAntSkills.skills(in: out).map(\.name) == ["release-bullets", "tone"])
        #expect(DesertAntSkills.skills(in: out).map(\.inProject) == [true, false])
    }
}

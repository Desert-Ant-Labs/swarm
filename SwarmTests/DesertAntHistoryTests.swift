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

struct DesertAntChatsTests {
    @Test func savedChatsAreRead() {
        let out = """
        @@chat 0629d4044ea7
        {"type":"session","cwd":"/Users/me/notes","id":"r1","systemPrompt":"Be br
        {"type":"user","id":"r2","text":"Sum up\\n the \\"plan\\"","timestamp":"2026-12-23T13:59:58.000Z"}
        "timestamp":"2026-12-23T14:11:30.000Z"
        @@chat bad id
        {}
        {}
        """
        let chats = DesertAntChats.chats(in: out)
        #expect(chats.map(\.id) == ["0629d4044ea7"])
        #expect(chats.first?.title == #"Sum up the "plan""#)
        #expect(chats.first?.folder == "/Users/me/notes")
        #expect(chats.first?.date == HostScan.isoDate("2026-12-23T14:11:30.000Z"))
    }

    /// A long message is cut mid-line, maybe inside an escape.
    @Test func aCutLineKeepsItsStart() {
        #expect(DesertAntChats.field("text", in: #"{"text":"caf\u00e9 and mo"#) == "café and mo")
        #expect(DesertAntChats.field("text", in: #"{"text":"caf\u00"#) == "caf")
        #expect(DesertAntChats.field("text", in: #"{"text":"a\\"#) == "a\\")
        #expect(DesertAntChats.field("cwd", in: "{}") == nil)
    }

    @Test func searchTakesEveryWord() {
        let chats = [PastChat(id: "1", title: "Fix the theme", folder: "/dev/web-app", date: nil), PastChat(id: "2", title: "Fix the post", folder: nil, date: nil)]
        #expect(PastChatsSheet.matching("fix web", in: chats).map(\.id) == ["1"])
        #expect(PastChatsSheet.matching(" ", in: chats).count == 2)
    }

    @Test func reopeningIsANewConversation() {
        let source = DesertAntTranscripts()
        #expect(source.startsNewConversation("/sessions 0629d4044ea7") && source.startsNewConversation("/new"))
        #expect(!source.startsNewConversation("/sessions") && !source.startsNewConversation("/think off"))
    }
}

struct DesertAntSchedulesTests {
    @Test func timesAsTheCLITakesThem() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
        // Wednesday, 08:05 in Amsterdam.
        let date = try #require(HostScan.isoDate("2026-12-23T07:05:00.000Z"))
        func words(_ r: TaskTiming.Repeat) -> String { TaskTiming(repeats: r, date: date).argument(calendar: calendar) }
        #expect(words(.daily) == "daily at 08:05")
        #expect(words(.weekdays) == "weekdays at 08:05")
        #expect(words(.weekly) == "every wed at 08:05")
        #expect(words(.hourly) == "every hour")
        #expect(words(.once) == "2026-12-23T07:05:00Z")
    }

    @Test func tasksAreRead() throws {
        let json = #"""
        [{"job":{"id":"job_a1","name":"Digest","schedule":"0 9 * * *","scheduleSummary":"Daily at 09:00","prompt":"Sum up","edition":"silver","readOnly":true,"tools":true,"enabled":true,"createdAt":1,"nextRunAt":2,"lastStatus":"error","runCount":1},"running":true,"nextIn":"in 3h"}]
        """#
        let tasks = try #require(ScheduledTask.list(in: json))
        #expect(tasks.map(\.id) == ["job_a1"] && tasks[0].running && tasks[0].failed)
        #expect(ScheduledTask.list(in: "[]")?.isEmpty == true)
        // Nothing printed is a machine that couldn't say, not one without tasks.
        #expect(ScheduledTask.list(in: "") == nil)
    }

    @Test func addingQuotesWhatYouTyped() {
        let script = DesertAntSchedules.addScript(prompt: "-n it's $HOME", when: "daily at 09:00", folder: "/a b", model: nil, edition: nil, writable: true)
        #expect(script.hasSuffix(#"da cron add --json --dir '/a b' --writable -- 'daily at 09:00' '-n it'\''s $HOME' 2>&1 >/dev/null && echo ok"#))
        #expect(DesertAntSchedules.problem(in: "ok\n") == nil)
        #expect(DesertAntSchedules.problem(in: "Error: Schedule cannot be empty.\n") == "Schedule cannot be empty.")
    }
}

import Foundation
import Testing
@testable import Swarm

/// Swarm reads the files of the Desert Ant CLI's integration spec as its own conformance
/// samples show them (desert-ant-cli docs/integration/fixtures, copied into Fixtures/).
struct DesertAntIntegrationTests {
    func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/DesertAntIntegration/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func theStatusFileNamesItsCapabilitiesAndLocks() throws {
        let s = try #require(DesertAntState.parse(try fixture("status.json"))).settings
        #expect(s.can("direct-locks-write") && s.can("status-locks") && s.can("paths-discovery"))
        #expect(!s.can("teleport"))
        let lock = try #require(s.locks?.first)
        #expect(lock.path == "chapters/ch2.md" && lock.start == 12 && lock.end == 14)
        #expect(lock.text == "The desert remembers every footstep.\nNothing moves fast in midday heat.\nWait for dusk.")
        #expect(s.mode == .ask && s.protectedPaths == ["chapters/final/**"] && s.isWriting)
    }

    @Test func locksJSONIsReadAsTheEnvelopeOrTheOldList() throws {
        let locks = LineLocks.stored(in: try fixture("locks.json"))
        #expect(locks.count == 1 && locks[0].id == "lock_7f12ab34" && locks[0].label == "Opening quote")
        let legacy = #"[{"id":"lock_A","relativePath":"notes.md","startLine":3,"endLine":3,"anchorText":"x","source":"user"}]"#
        #expect(LineLocks.stored(in: legacy).map(\.start) == [3])
    }

    @Test func aLockFollowsItsTextWhenLinesAreAddedAbove() throws {
        let lock = try #require(LineLocks.stored(in: try fixture("locks.json")).first)
        var lines = (1...20).map { "line \($0)" }
        lines.replaceSubrange(11...13, with: ["The desert remembers every footstep.", "Nothing moves fast in midday heat.", "Wait for dusk."])
        #expect(LineLocks.placed(lock, in: lines).start == 12)
        let moved = ["new", "lines", "above"] + lines
        let placed = LineLocks.placed(lock, in: moved)
        #expect(placed.start == 15 && placed.end == 17)
        // With its text changed, the lock stays where it was saved.
        var edited = lines
        edited[12] = "Something moves."
        #expect(LineLocks.placed(lock, in: edited).start == 12)
    }

    @Test func aNewLockHoldsItsLinesVerbatimWithAnAnchor() {
        let text = "# Title\n\nFirst line\nSecond line\n"
        let entry = LineLocks.entry(path: "post.md", start: 2, end: 4, in: text, now: Date(timeIntervalSince1970: 0), id: "lock_TEST")
        #expect(entry["lockedText"] as? String == "\nFirst line\nSecond line")
        #expect(entry["anchorText"] as? String == "First line")
        #expect(entry["startLine"] as? Int == 2 && entry["endLine"] as? Int == 4)
        #expect(entry["source"] as? String == "user" && entry["createdAt"] as? String == "1970-01-01T00:00:00Z")
    }

    @Test func thePathsCommandNamesTheFiles() throws {
        let paths = try #require(DesertAntFiles.paths(in: try fixture("paths.json")))
        #expect(paths.locksFile?.hasSuffix("/locks.json") == true)
        #expect(paths.permissionsFile?.hasSuffix("/permissions.json") == true)
        #expect(paths.commandsDir?.hasSuffix("/.desertant/commands") == true)
        #expect(paths.globalCommandsDir != nil)
    }

    @Test func allowRulesAreKeptAsTheCLIKeepsThem() throws {
        #expect(DesertAntFiles.rule("edit:docs/*.md") as? [String: String] == ["kind": "write", "pattern": "docs/*.md"])
        #expect(DesertAntFiles.rule("drafts/*.md") as? [String: String] == ["kind": "write", "pattern": "drafts/*.md"])
        #expect(DesertAntFiles.rule("run:swift test") as? [String: String] == ["kind": "command", "pattern": "run:swift test"])
        #expect(DesertAntFiles.rule("web:Docs.Swift.org") as? [String: String] == ["kind": "network", "pattern": "docs.swift.org"])
        #expect(DesertAntFiles.rule("git:Stage") as? [String: String] == ["kind": "write", "pattern": "git:stage"])
        #expect(DesertAntFiles.rule("  ") == nil)
        // The rules in the spec's sample read back as the chat shows them.
        let sample = try #require(try JSONSerialization.jsonObject(with: Data(try fixture("permissions.json").utf8)) as? [String: Any])
        let rules = try #require(sample["rules"] as? [[String: String]])
        #expect(rules.contains(["kind": "command", "pattern": "run:swift test"]))
    }

    @Test func permissionChangesBecomeFileChanges() {
        func ops(_ change: ChatSettingChange, _ s: ChatSettings = ChatSettings()) -> [String]? {
            DesertAntFiles.permissionOps(for: change, from: s)?.map { "\($0.json["op"]!) \($0.json["key"]!)" }
                .filter { !$0.hasPrefix("fallback") }
        }
        #expect(ops(.protect("pricing.md")) == ["append protectedPaths"])
        #expect(ops(.unprotect("pricing.md")) == ["remove protectedPaths"])
        #expect(ops(.clearProtected) == ["set protectedPaths"])
        #expect(ops(.allow("run:swift test")) == ["append rules"])
        #expect(ops(.disallow("run:swift test")) == ["removeMatching rules"])
        #expect(ops(.autoEdit(.project)) == ["set autoEdit"])
        var project = ChatSettings()
        project.autoEdit = .project
        #expect(ops(.autoEdit(.off), project) == ["set autoEdit"])
        // This chat's own state, the web and the rest stay commands.
        #expect(ops(.autoEdit(.chat)) == nil && ops(.autoEdit(.off)) == nil)
        #expect(ops(.web(.ask)) == nil && ops(.mode(.plan)) == nil && ops(.context("64k")) == nil)
    }

    @Test func aChatWritesFilesOnlyWithEveryCapabilityItNeeds() throws {
        var s = ChatSettings()
        #expect(!s.can(all: DesertAntFiles.locksWrite))
        s.capabilities = ["direct-locks-write", "paths-discovery"]
        #expect(!s.can(all: DesertAntFiles.locksWrite))
        s = try #require(DesertAntState.parse(try fixture("status.json"))).settings
        #expect(s.can(all: DesertAntFiles.locksWrite) && s.can(all: DesertAntFiles.permissionsWrite))
    }

    @Test func theWriteScriptCarriesItsChangesWithTheVersionFirst() {
        let script = DesertAntFiles.writeScript(file: "/s/locks.json", listKey: "locks", ops: [.removeMatching("locks", ["id": "lock_A"])])
        #expect(script.hasPrefix("perl -e '"))
        #expect(script.hasSuffix(#"'/s/locks.json' 'locks' '[{"key":"schemaVersion","op":"fallback","value":1},{"key":"locks","match":{"id":"lock_A"},"op":"removeMatching"}]'"#))
    }

    @Test func theCommandListsSkillsGetTheirTags() throws {
        let commands = DesertAntTranscripts.commands(in: try fixture("commands.json"))
        #expect(commands.contains { $0.name == "proofread" && $0.tag == "Writing" })
    }

    @Test func aMacsTmpIsThePrivateTmp() {
        #expect(LineLocks.relative("/private/tmp/p/notes.md", in: "/tmp/p") == "notes.md")
        #expect(LineLocks.relative("/tmp/p/notes.md", in: "/private/tmp/p/") == "notes.md")
    }
}

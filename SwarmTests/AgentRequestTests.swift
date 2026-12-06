import Foundation
import Testing
@testable import Swarm

/// Requests agents send through the app to another host: every field is checked before anything runs.
struct AgentRequestTests {
    private static let hosts: Set<String> = ["mini", "studio"]
    private static let now: Double = 1_800_000_000

    private static func command(_ json: String, from: String = "mini", at: Double = now) -> HostCommands.Command {
        let line = "\(Int(at))~|~/agent~|~request~|~\(Data(json.utf8).base64EncodedString())"
        return HostCommands.parse(Substring(line), host: from)!
    }

    private static func parse(_ json: String, from: String = "mini", at: Double = now) -> Result<AgentRequest, AgentRequest.Invalid> {
        AgentRequest.parse(command(json, from: from, at: at), hosts: hosts, now: now)
    }

    private static func request(id: String = "abcdefgh-1234", verb: String, host: String?, args: [String]) -> String {
        var object: [String: Any] = ["id": id, "verb": verb, "args": args]
        if let host { object["host"] = host }
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    /// The same request SwarmHostTests encodes in host/SwarmTools.
    @Test func readsTheCLIsWireFormat() throws {
        let r = try Self.parse(#"{"args":["web","60"],"host":"mini","id":"abcdefgh-1234","verb":"read"}"#, from: "studio").get()
        #expect(r == AgentRequest(id: "abcdefgh-1234", verb: "read", host: "mini", args: ["web", "60"], from: "studio"))
        #expect(!r.writes)
    }

    @Test func acceptsEachVerbsForm() {
        let good: [(String, String?, [String])] = [
            ("hosts", nil, []),
            ("list", nil, []),
            ("list", "studio", []),
            ("read", "studio", ["api", "60"]),
            ("send", "studio", ["api", "run the tests\nand more"]),
            ("group", "studio", ["api", "Tests"]),
            ("group", "studio", ["api"]),
            ("close", "studio", ["api"]),
            ("new", "studio", ["api"]),
            ("new", "studio", ["api", "-d", "/srv", "-g", "Web", "--", "npm", "start"]),
        ]
        for (verb, host, args) in good {
            #expect((try? Self.parse(Self.request(verb: verb, host: host, args: args)).get()) != nil, "\(verb) \(args)")
        }
    }

    @Test func usageIsAReadAsJSON() throws {
        let all = try Self.parse(Self.request(verb: "usage", host: nil, args: ["--json"])).get()
        #expect(all.host == nil && !all.writes)
        #expect((try? Self.parse(Self.request(verb: "usage", host: "studio", args: ["--json"])).get()) != nil)
        #expect((try? Self.parse(Self.request(verb: "usage", host: nil, args: [])).get()) == nil)
        #expect((try? Self.parse(Self.request(verb: "usage", host: nil, args: ["--json", "x"])).get()) == nil)
    }

    @Test func usageAcrossHostsKeepsEachReportAndNamesTheSilentOnes() throws {
        let report = #"{"agents":[{"agent":"Claude","windows":[{"key":"seven_day","label":"Weekly","percent":90}]}]}"#
        let reply = AgentRequest.usageAllReply([("mini", .init(code: 0, out: report, err: "")), ("pi", nil)])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(reply.out.utf8)) as? [String: Any])
        let hosts = try #require(object["hosts"] as? [[String: Any]])
        #expect(hosts.map { $0["host"] as? String } == ["mini", "pi"])
        #expect(hosts[0]["report"] != nil && hosts[1]["report"] == nil)
    }

    @Test func refusesWhatTheCLINeverSends() {
        let bad: [(String, String?, [String], AgentRequest.Invalid)] = [
            ("sh", "studio", ["-c", "rm -rf ~"], .badVerb),
            ("open", "studio", ["/etc"], .badVerb),
            ("read", "elsewhere", ["api", "60"], .unknownHost),
            ("read", nil, ["api", "60"], .badArguments),
            ("read", "studio", ["api", "lots"], .badArguments),
            ("read", "studio", ["api", "999999"], .badArguments),
            ("read", "studio", ["-t", "60"], .badArguments),
            ("send", "studio", ["api"], .badArguments),
            ("send", "studio", ["", "hi"], .badArguments),
            ("close", "studio", ["api", "now"], .badArguments),
            ("hosts", "studio", [], .badArguments),
            ("list", nil, ["--all"], .badArguments),
            ("new", "studio", ["api", "npm", "start"], .badArguments),
            ("new", "studio", ["api", "-x", "y"], .badArguments),
            ("new", "studio", ["api", "-d"], .badArguments),
            ("new", "studio", ["api", "--"], .badArguments),
            ("send", "studio", ["api", String(repeating: "x", count: 40_000)], .badArguments),
            ("send", "studio", ["api", "a\0b"], .badArguments),
        ]
        for (verb, host, args, why) in bad {
            #expect(Self.parse(Self.request(verb: verb, host: host, args: args)) == .failure(why), "\(verb) \(args)")
        }
    }

    @Test func refusesBadIDsOldRequestsAndUnknownSenders() {
        #expect(Self.parse(Self.request(id: "../../.ssh/x", verb: "hosts", host: nil, args: [])) == .failure(.badID))
        #expect(Self.parse(Self.request(id: "short", verb: "hosts", host: nil, args: [])) == .failure(.badID))
        #expect(Self.parse(Self.request(verb: "hosts", host: nil, args: []), at: Self.now - 60) == .failure(.stale))
        #expect(Self.parse(Self.request(verb: "hosts", host: nil, args: []), from: "intruder") == .failure(.unknownHost))
        #expect(Self.parse("not json") == .failure(.malformed))
        #expect(Self.parse(#"{"id":"abcdefgh-1234"}"#) == .failure(.malformed))
    }

    @Test func aRefusedRequestStillGetsAnAnswer() {
        let bad = Self.command(Self.request(verb: "sh", host: "studio", args: []), from: "studio")
        #expect(AgentRequest.replyTo(bad, hosts: Self.hosts, now: Self.now)?.id == "abcdefgh-1234")
        #expect(AgentRequest.replyTo(bad, hosts: Self.hosts, now: Self.now)?.from == "studio")
        let old = Self.command(Self.request(verb: "sh", host: "studio", args: []), at: Self.now - 60)
        #expect(AgentRequest.replyTo(old, hosts: Self.hosts, now: Self.now) == nil)
        let badID = Self.command(Self.request(id: "a;b", verb: "hosts", host: nil, args: []))
        #expect(AgentRequest.replyTo(badID, hosts: Self.hosts, now: Self.now) == nil)
    }

    @Test func runQuotesEveryValue() throws {
        let run = AgentRequest.run(["send", "api", "'; rm -rf ~; echo '"], writes: true)
        #expect(run.retry == .unsent)
        guard case .script(let script) = run.body else { Issue.record("not a script"); return }
        #expect(script.contains(#""$HOME/.cache/swarm/bin/swarm" 'send' 'api' ''\''; rm -rf ~; echo '\'''"#))
        #expect(AgentRequest.run(["read", "api", "60"], writes: false).retry == .idempotent)
        #expect(AgentRequest.claim("abcdefgh-1234").retry == .unsent)
        #expect(AgentRequest.claim("abcdefgh-1234").parse("claimed\n"))
        #expect(!AgentRequest.claim("abcdefgh-1234").parse(""))
    }

    @Test func runOutputParses() {
        let err = Data("swarm: no session named x\n".utf8).base64EncodedString()
        #expect(AgentRequest.Reply.parse("1\n\(err)\n") == AgentRequest.Reply(code: 1, out: "", err: "swarm: no session named x\n"))
        #expect(AgentRequest.Reply.parse("0\n\na\tb\nc") == AgentRequest.Reply(code: 0, out: "a\tb\nc", err: ""))
        #expect(AgentRequest.Reply.parse("garbage").code == 1)
    }

    @Test func replyWireFormatMatchesTheCLI() throws {
        let reply = AgentRequest.Reply(code: 0, out: "x", err: "")
        #expect(String(decoding: reply.encoded, as: UTF8.self) == #"{"code":0,"err":"","out":"x"}"#)
        let write = AgentRequest.write(reply, id: "abcdefgh-1234")
        #expect(write.retry == .unsent)
        #expect(write.shellLine.contains(reply.encoded.base64EncodedString()))
        #expect(write.shellLine.contains("'abcdefgh-1234'.new"))
    }

    @Test func bigOutputIsCut() {
        let long = String(repeating: "line\n", count: 30_000)
        let read = AgentRequest.Reply(code: 0, out: "first\n" + long + "last", err: "").fitted(keepingEnd: true)
        #expect(read.out.utf8.count < AgentRequest.maxReplyBytes)
        #expect(read.out.hasSuffix("last") && read.err.contains("cut"))
        let list = AgentRequest.Reply(code: 0, out: "first\n" + long, err: "").fitted(keepingEnd: false)
        #expect(list.out.hasPrefix("first"))
    }

    @Test func hostsAndListAll() {
        let hosts = AgentRequest.hostsReply([("mini", .ok(3)), ("studio", .failed("x")), ("pi", nil)], from: "mini")
        #expect(hosts.out == "mini\tconnected\t3 sessions\tthis machine\nstudio\tunreachable\t-\npi\tconnecting\t-")
        let all = AgentRequest.listAllReply([
            ("mini", AgentRequest.Reply(code: 0, out: "api\tnode\t/srv\tWeb\nweb\tzsh\t~\t", err: "")),
            ("studio", nil),
        ])
        #expect(all.out == "mini/api\tnode\t/srv\tWeb\nmini/web\tzsh\t~\t")
        #expect(all.err == "swarm: studio didn't answer")
        #expect(all.code == 0)
        #expect(AgentRequest.listAllReply([("studio", nil)]).code == 1)
    }
}

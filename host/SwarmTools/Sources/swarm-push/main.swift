// swarm-push: pushes to the phones running Swarm when Claude Code needs you or finishes, or a plan
// window reaches the share a phone set, run as Claude Code's Notification, Stop and UserPromptSubmit
// hook. The app writes each phone's token to
// ~/.local/state/swarm/push. Sending takes the APNs key in ~/.config/swarm/apns: on this machine, or on
// the one its config names as RELAY. With neither, nothing is sent.
//
//   swarm-push            the hook: reads Claude Code's event on stdin
//   swarm-push --test     sends a test push to every phone, and says how it went
//   swarm-push --message <text>   sends text from this session, for `swarm notify`
//   swarm-push --deliver  for a relay: sends the pushes another machine hands it on stdin
//   swarm-push --usage    sends the plan usage pushes that are due, started by the hook
//
// Swarm installs this as ~/.cache/swarm/bin/swarm-push on macOS hosts. Other hosts get
// Swarm/Tmux/HostKit/swarm-push.pl, since a Linux host has no Swift runtime or CryptoKit:
// the two keep the same behavior, files and relay protocol.
import Foundation
import SwarmHost

let paths = Paths()
let environment = ProcessInfo.processInfo.environment
/// A finished session waits this long before its push, which is dropped if the session moves on.
let settle = Double(environment["SWARM_PUSH_SETTLE"] ?? "") ?? 30
/// One push a minute makes a sound; the rest in that minute arrive silently.
let soundGap: Double = 60
let config = Pairs.parse(Files.read(paths.apns + "/config") ?? "")
let keyPath = paths.apns + "/" + (config["KEY"] ?? "AuthKey.p8")
var hasKey: Bool { FileManager.default.isReadableFile(atPath: keyPath) }
func now() -> Double { Date().timeIntervalSince1970 }

// MARK: - The hook

/// What waits in the background for a push to go: written by the hook, read by `--queued`.
struct Job: Codable {
    var kind: PushKind
    var session: PushSession
    var title: String
    var body: String
    var mark: String
    var tokens: [String]
    /// The transcript entry the push is about.
    var message: String?
}

/// A push for the event, sent from a detached copy of this program so Claude Code never waits on it.
/// Every event marks the session as having moved on, which cancels a finished push still waiting.
func hook() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let event = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] else { return }
    var all = phones()
    guard !all.isEmpty else { return }
    // Any event can be the first after a plan window reached a phone's share.
    if !dueUsage(all).isEmpty { _ = spawnDetached(["--usage"]) }
    // Swarm shows tmux sessions; others have no row to open.
    guard let session = tmuxSession() else { return }
    let name = event["hook_event_name"] as? String ?? ""
    let mark = markSession(session)
    let kind: PushKind, body: String
    switch name {
    case "Notification":
        kind = .needs
        // Claude Code's reminder after a minute idle repeats the Stop push before it.
        if event["notification_type"] as? String == "idle_prompt" { return }
        let message = event["message"] as? String ?? ""
        if message.range(of: "waiting for your input", options: .caseInsensitive) != nil { return }
        // Like a message from the session: its name, then what it asks.
        body = message.isEmpty ? "Claude is waiting for your answer." : message
    case "Stop":
        if event["stop_hook_active"] as? Bool == true { return }
        kind = .done
        // Its name, then the start of Claude's reply.
        body = (event["transcript_path"] as? String).flatMap(lastReply) ?? "Claude replied."
    default:
        // UserPromptSubmit and the rest: only the mark.
        return
    }
    // Each phone's own settings, and its rule for this session, say whether it wants this.
    all = all.filter { $0.wants(kind, session) && !$0.isLooking(at: session, now: now()) }
    guard !all.isEmpty else { return }
    // The message it's about: Claude's reply, or for a question its latest step, which asks it.
    let message = (event["transcript_path"] as? String).flatMap { transcriptTail($0) }
        .flatMap { PushText.lastEntry(transcriptTail: $0, withText: kind == .done) }
    let job = Job(kind: kind, session: session, title: session.name, body: body, mark: mark, tokens: all.map(\.token), message: message)
    let file = paths.pushState + "/job-" + UUID().uuidString
    guard let data = try? JSONEncoder().encode(job), (try? Files.write(data, to: file)) != nil else { return }
    if !spawnDetached(["--queued", file]) { unlink(file) }
}

/// `--queued <job>`: the detached half of the hook.
func queued(_ file: String) {
    defer { unlink(file) }
    guard let data = FileManager.default.contents(atPath: file), let job = try? JSONDecoder().decode(Job.self, from: data) else { return }
    unlink(file)
    if job.kind == .done {
        usleep(useconds_t(settle * 1_000_000))
        guard isCurrent(job.session, job.mark) else { return }
    }
    // Read again at send time: the user may have opened the session while it waited.
    let targets = phones().filter { job.tokens.contains($0.token) && !$0.isLooking(at: job.session, now: now()) }
    guard !targets.isEmpty else { return }
    let sound = soundTurn()
    _ = sendAll(targets.map { OutgoingPush.make(for: $0, session: job.session, kind: job.kind, title: job.title, body: job.body, sound: sound,
                                                    message: job.message) })
}

/// Runs this program again in its own session, with no terminal or pipes of the hook's, and doesn't wait.
func spawnDetached(_ arguments: [String]) -> Bool {
    guard let me = Bundle.main.executablePath else { return false }
    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    defer { posix_spawnattr_destroy(&attr) }
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    for fd in [0, 1, 2] as [Int32] {
        posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
    }
    let argv = ([me] + arguments).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    return posix_spawn(&pid, me, &actions, &attr, argv, environ) == 0
}

/// The session's latest event, in a file of its own: a finished push still waiting checks it is
/// still the latest before it goes.
func markSession(_ session: PushSession) -> String {
    Files.ensurePrivateDirectory(paths.pushState)
    let mark = String(format: "%.6f %d", now(), getpid())
    try? Files.write(Data(mark.utf8), to: markPath(session))
    return mark
}

func isCurrent(_ session: PushSession, _ mark: String) -> Bool {
    Files.read(markPath(session)) == mark
}

/// Named by the session's key in hex, since a session name can hold anything.
func markPath(_ session: PushSession) -> String {
    paths.pushState + "/" + session.key.utf8.map { String(format: "%02x", $0) }.joined()
}

/// Whether this push may make a sound: the first in a minute does.
func soundTurn() -> Bool {
    Files.ensurePrivateDirectory(paths.pushState)
    let path = paths.pushState + "/sound"
    let last = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    if now() - last < soundGap { return false }
    try? Files.write(Data(), to: path)
    return true
}

// MARK: - Plan usage

var usageMarks: String { paths.pushState + "/usage-alerts" }

func dueUsage(_ phones: [Phone]) -> [UsageAlert.Due] {
    guard phones.contains(where: { $0.usageThreshold != nil }), let claude = UsageReport.claude(paths: paths) else { return [] }
    let sent = Set(UsageAlert.parseMarks(Files.read(usageMarks) ?? ""))
    return UsageAlert.due(phones: phones, report: UsageReport(agents: [claude]), sent: sent, now: now())
}

/// `--usage`: one at a time, so two events close together push once. The marks are written before
/// sending: a push lost on the way is better than one each event.
func usagePushes() {
    Files.ensurePrivateDirectory(paths.pushState)
    let lock = paths.pushState + "/usage-lock"
    if let made = (try? FileManager.default.attributesOfItem(atPath: lock)[.modificationDate] as? Date), now() - made.timeIntervalSince1970 > 120 {
        rmdir(lock)
    }
    guard mkdir(lock, 0o700) == 0 else { return }
    defer { rmdir(lock) }
    let all = phones()
    let due = dueUsage(all)
    guard !due.isEmpty else { return }
    let marks = UsageAlert.kept(UsageAlert.parseMarks(Files.read(usageMarks) ?? ""), now: now()) + due.map(\.mark)
    try? Files.write(Data((marks.joined(separator: "\n") + "\n").utf8), to: usageMarks)
    let sound = soundTurn()
    let host = shortHost()
    _ = sendAll(UsageAlert.byPhone(due).compactMap { token, due in
        guard let phone = all.first(where: { $0.token == token }), let first = due.first else { return nil }
        let text = UsageAlert.text(due, host: host, now: Date())
        return OutgoingPush.usage(for: phone, agent: first.agent, window: first.window.key, title: text.title, body: text.body, sound: sound)
    })
}

// MARK: - Messages and tests

/// A push an agent sends because you asked for one: it goes whatever the settings say about needing
/// you or finishing, and whether you look at the session, but not to a phone with notifications off,
/// nor for a session set to Off.
func message(_ text: String) -> Int32 {
    let text = PushText.oneLine(text, limit: 500)
    guard !text.isEmpty else { print("Usage: swarm notify <text>"); return 2 }
    var all = phones()
    guard !all.isEmpty else { print("No phones: open Swarm on your phone while it can reach this machine."); return 1 }
    let session = tmuxSession() ?? .none(shortHost())
    all = all.filter { ($0.rules[session.key] ?? "") != "off" }
    guard !all.isEmpty else { print("Not sent: notifications are off for this session."); return 1 }
    let result = sendAll(all.map { OutgoingPush.make(for: $0, session: session, kind: .needs, title: session.name, body: text, sound: true) })
    let sent = result.values.filter { $0 == "ok" }.count
    if sent > 0 {
        print("Sent to \(sent) phone\(sent == 1 ? "" : "s").")
    } else {
        print("Not sent: " + result.values.sorted().joined(separator: ", "))
    }
    return sent > 0 ? 0 : 1
}

func test() -> Int32 {
    let all = phones()
    guard !all.isEmpty else { print("No phones yet: open Swarm on your phone while it can reach this machine."); return 1 }
    let session = PushSession.none("Swarm")
    let result = sendAll(all.map {
        OutgoingPush.make(for: $0, session: session, kind: .needs, title: "Swarm", body: "Pushes from \(shortHost()) reach this phone.", sound: true)
    })
    var failed = 0
    for phone in all {
        let status = result[phone.token] ?? "not sent"
        if status != "ok" { failed += 1 }
        let label = (status == "ok" ? "ok" : "FAIL").padding(toLength: 6, withPad: " ", startingAt: 0)
        print("  \(label) \(phone.token.prefix(8))… (\(phone.host), \(status))")
    }
    return failed > 0 ? 1 : 0
}

// MARK: - Phones and sessions

/// The phones the app registered here, one file per token.
func phones() -> [Phone] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.push)) ?? []
    return names.sorted().compactMap { token in
        guard Phone.isValidToken(token), let text = Files.read(paths.push + "/" + token) else { return nil }
        return Phone.parse(token: token, text: text)
    }
}

/// The tmux session the hook runs in, as Swarm names it.
func tmuxSession() -> PushSession? {
    guard let tmux = environment["TMUX"], !tmux.isEmpty else { return nil }
    let socket = Tmux.socket(environment: environment)
    guard let name = Tmux.sessionName(pane: environment["TMUX_PANE"]) else { return nil }
    // Typing in the last 45 seconds, from any client of the session: someone is there.
    let clients = Tmux.run(["list-clients", "-t", name, "-F", "#{client_activity}"])
    let typing = clients.out.split(separator: "\n").contains { Double($0).map { now() - $0 < 45 } ?? false }
    return PushSession(name: name, key: "\(socket)/\(name)", socket: socket, typing: typing)
}

/// The first lines of Claude's last reply, from the last 256 KB of the transcript.
func lastReply(_ path: String) -> String? {
    transcriptTail(path).flatMap { PushText.lastReply(transcriptTail: $0) }
}

/// The last 256 KB of the transcript.
func transcriptTail(_ path: String) -> Data? {
    guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    try? handle.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
    return handle.readDataToEndOfFile()
}

func shortHost() -> String {
    var buffer = [CChar](repeating: 0, count: 256)
    guard gethostname(&buffer, buffer.count) == 0 else { return "this machine" }
    let name = String(cString: buffer)
    return name.split(separator: ".").first.map(String.init) ?? "this machine"
}

// MARK: - Sending

/// Sends the pushes with the key here, or hands them to the relay. Returns token: status, and forgets
/// the phones Apple says are gone.
func sendAll(_ pushes: [OutgoingPush]) -> [String: String] {
    guard !pushes.isEmpty else { return [:] }
    var result: [String: String] = [:]
    if hasKey {
        for push in pushes { result[push.token] = deliver(push) }
    } else if let relay = config["RELAY"], !relay.isEmpty {
        result = viaRelay(relay, pushes)
    } else {
        return Dictionary(uniqueKeysWithValues: pushes.map { ($0.token, "no key here and no RELAY in ~/.config/swarm/apns/config") })
    }
    for (token, status) in result where status == "gone" {
        unlink(paths.push + "/" + token)
        note("forgot \(token): Apple says the app is gone from that phone")
    }
    for (token, status) in result.sorted(by: { $0.key < $1.key }) where status != "ok" { note("\(token) \(status)") }
    return result
}

func viaRelay(_ relay: String, _ pushes: [OutgoingPush]) -> [String: String] {
    // A host name, never an ssh option.
    guard !relay.hasPrefix("-") else { return Dictionary(uniqueKeysWithValues: pushes.map { ($0.token, "relay failed") }) }
    let input = pushes.map { $0.relayLine + "\n" }.joined()
    let ran = Run.run("ssh", ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", relay, "~/.cache/swarm/bin/swarm-push --deliver"],
                      input: Data(input.utf8), timeout: 90)
    if ran.status == 127 { return Dictionary(uniqueKeysWithValues: pushes.map { ($0.token, "relay unreachable") }) }
    var result = OutgoingPush.relayResults(ran.out)
    for push in pushes where result[push.token] == nil { result[push.token] = "relay failed" }
    return result
}

/// `--deliver`: pushes another machine hands over, one a line, each answered with its status.
func relayed() {
    while let line = readLine() {
        guard let push = OutgoingPush.fromRelayLine(line) else { continue }
        print("\(push.token) \(hasKey ? deliver(push) : "fail:no-key-on-relay")")
    }
}

/// One push to Apple, over HTTP/2: ok, gone (the token is dead), or fail:<reason>.
func deliver(_ push: OutgoingPush) -> String {
    guard let jwt = providerToken() else { return "fail:cannot-sign" }
    guard !push.topic.isEmpty, push.topic.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else {
        return "fail:bad-topic"
    }
    let host = push.env == "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com"
    guard let url = URL(string: "https://\(host)/3/device/\(push.token)") else { return "fail:bad-token" }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.httpBody = push.payload
    request.setValue("bearer \(jwt)", forHTTPHeaderField: "authorization")
    request.setValue(push.topic, forHTTPHeaderField: "apns-topic")
    request.setValue("alert", forHTTPHeaderField: "apns-push-type")
    request.setValue("10", forHTTPHeaderField: "apns-priority")
    // Checked here too, since a relay takes it from another machine.
    let collapse = OutgoingPush.collapseID(push.collapse)
    if !collapse.isEmpty { request.setValue(collapse, forHTTPHeaderField: "apns-collapse-id") }
    // URLSession speaks HTTP/2 to Apple on its own, which APNs requires.
    let done = DispatchSemaphore(value: 0)
    let box = Answer()
    URLSession.shared.dataTask(with: request) { data, response, error in
        box.code = (response as? HTTPURLResponse)?.statusCode ?? 0
        box.data = data ?? Data()
        box.failed = error != nil
        done.signal()
    }.resume()
    done.wait()
    if box.failed && box.code == 0 { return "fail:network" }
    let reason = ((try? JSONSerialization.jsonObject(with: box.data)) as? [String: Any])?["reason"] as? String ?? ""
    if box.code == 200 { return "ok" }
    if box.code == 410 || ["BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"].contains(reason) { return "gone" }
    if reason.contains("ProviderToken") { unlink(paths.jwtCache) }
    return "fail:" + (reason.isEmpty ? "http-\(box.code)" : reason)
}

final class Answer: @unchecked Sendable {
    var code = 0
    var data = Data()
    var failed = false
}

/// The token Apple takes, made with the key and kept for 40 minutes. The key is read here and
/// nowhere else, and never printed or logged.
func providerToken() -> String? {
    if let text = Files.read(paths.jwtCache), let jwt = ProviderToken.cached(text, now: now()) { return jwt }
    guard let kid = config["KEY_ID"], let team = config["TEAM_ID"], !kid.isEmpty, !team.isEmpty,
          let pem = Files.read(keyPath) else { return nil }
    let issued = Int(now())
    guard let jwt = try? ProviderToken.make(keyPEM: pem, keyID: kid, teamID: team, issuedAt: issued) else { return nil }
    Files.ensurePrivateDirectory(paths.cache)
    try? Files.write(Data("\(issued) \(jwt)\n".utf8), to: paths.jwtCache)
    return jwt
}

/// A line in the log, which keeps only its last 200.
func note(_ text: String) {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
    var lines = (Files.read(paths.pushLog) ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if lines.last == "" { lines.removeLast() }
    lines.append("\(formatter.string(from: Date())) \(text)")
    Files.ensurePrivateDirectory(paths.cache)
    try? Files.write(Data((lines.suffix(200).joined(separator: "\n") + "\n").utf8), to: paths.pushLog)
}

// MARK: - Main

var arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first ?? "" {
case "--deliver": relayed()
case "--test": exit(test())
case "--message": exit(message(arguments.dropFirst().joined(separator: " ")))
case "--queued": if arguments.count > 1 { queued(arguments[1]) }
case "--usage": usagePushes()
case "--version": print("swarm-push \(SwarmTools.version)")
default: hook()
}
exit(0)

import Foundation
import Observation

/// What an agent reports beside its transcript: usage, the account and slash commands, each
/// read on its own clock, since each costs a round trip and changes at its own pace. Only the
/// clocks run on the main actor; the plugin reads off it.
@MainActor
@Observable
final class AgentExtrasReader {
    private enum Timing {
        static let usage: TimeInterval = 10
        /// Rarely: it's reread as the usage detail opens (`refresh`) and after a sign-in seen on
        /// screen (`signInEnded`). This catches a switch made elsewhere, for the ring's limits.
        static let account: TimeInterval = 300
        static let commands: TimeInterval = 60
    }

    private(set) var usage: SessionUsage?

    #if DEBUG
    /// Demo mode's usage, which no machine reports.
    func showDemo(_ usage: SessionUsage) {
        self.usage = usage
        slashCommands = DemoMode.antCommands
        lastCommandsRead = .distantFuture
    }
    #endif
    /// Read from the host's settings, so every session of this agent on the host shares it: a
    /// switch to another account shows in all of them at once, not in each on its own clock.
    var account: AgentAccount? { HostAccounts.shared.accounts[accountKey] }
    private var accountKey: String { "\(agent)|\(host.name)" }
    private(set) var slashCommands: [SlashCommand] = []

    /// The latest plan limits per agent and account. Limits belong to the account, so a host
    /// without fresh ones shows the latest read from any host signed in to the same one.
    private static var planLimits: [String: [SessionUsage.Limit]] = [:]
    private var limitsKey: String? { account.map { "\(agent)|\($0.email)" } }

    private let host: Host
    private let project: String
    private let agent: AgentKind
    private let source: any TranscriptSource
    @ObservationIgnored private var lastUsageRead = Date.distantPast
    @ObservationIgnored private var lastCommandsRead = Date.distantPast
    @ObservationIgnored private var readingCommands = false

    init(host: Host, project: String, agent: AgentKind, source: any TranscriptSource) {
        self.host = host
        self.project = project
        self.agent = agent
        self.source = source
    }

    /// Reads what's due: usage often, the account rarely, the commands the first time.
    func readDue(conversationID: String?) async {
        let now = Date.now
        let usageDue = now.timeIntervalSince(lastUsageRead) > Timing.usage
        let accountDue = HostAccounts.shared.due(accountKey, every: Timing.account)
        if usageDue { lastUsageRead = now }
        async let commands: Void = lastCommandsRead == .distantPast ? readCommands(olderThan: 0) : ()
        async let usage = usageDue ? readUsage(conversationID: conversationID) : nil
        async let account = accountDue ? source.account(on: host) : nil
        if let account = await account { HostAccounts.shared.set(account, for: accountKey) }
        if let usage = await usage, usage != self.usage { self.usage = usage }
        await commands
    }

    /// The account and usage now, as you open their detail.
    func refresh(conversationID: String?) {
        HostAccounts.shared.expire(accountKey)
        lastUsageRead = .distantPast
        Task { await readDue(conversationID: conversationID) }
    }

    /// After a sign-in: the account and usage again in a few seconds, once the agent has saved
    /// the new login, and once more in case it was slow.
    func signInEnded(conversationID: String?) {
        Task {
            for delay in [3, 10] {
                try? await Task.sleep(for: .seconds(delay))
                HostAccounts.shared.expire(accountKey)
                lastUsageRead = .distantPast
                await readDue(conversationID: conversationID)
            }
        }
    }

    /// Rereads the slash commands at most once per `age` seconds, so new skills on the host show up.
    func readCommands(olderThan age: TimeInterval = Timing.commands) async {
        guard !readingCommands, Date.now.timeIntervalSince(lastCommandsRead) > age else { return }
        readingCommands = true
        defer { readingCommands = false }
        lastCommandsRead = .now
        let found = await source.commands(project: project, on: host)
        if found != slashCommands { slashCommands = found }
    }

    private func readUsage(conversationID: String?) async -> SessionUsage? {
        guard let conversationID, var found = await source.usage(conversation: conversationID, on: host) else { return nil }
        guard let key = limitsKey else { return found }
        if !found.limits.isEmpty {
            Self.planLimits[key] = found.limits
        } else if !found.onAPIKey, let shared = Self.planLimits[key] {
            found = found.withLimits(shared)
        }
        return found
    }
}

/// The account each agent is signed in to on each host, shared by every session there, with when
/// it was last read, so a host is read once however many sessions it has.
@MainActor
@Observable
final class HostAccounts {
    static let shared = HostAccounts()
    private(set) var accounts: [String: AgentAccount] = [:]
    @ObservationIgnored private var lastRead: [String: Date] = [:]

    /// Whether `key` is due a read; if so, it counts as read now, so sessions don't read it together.
    func due(_ key: String, every interval: TimeInterval) -> Bool {
        let now = Date.now
        guard now.timeIntervalSince(lastRead[key] ?? .distantPast) > interval else { return false }
        lastRead[key] = now
        return true
    }

    func set(_ account: AgentAccount, for key: String) {
        if accounts[key] != account { accounts[key] = account }
    }

    func expire(_ key: String) { lastRead[key] = nil }
}

import Foundation

/// The settings a chat reports and takes by command, for an agent that keeps them (Desert Ant):
/// the web, editing without asking, the project's allowlist, the context window and the reply's
/// limits. Each is nil while the chat doesn't say, so an older version offers only what it reports.
struct ChatSettings: Hashable, Codable, Sendable {
    var web: Bool?
    /// Web requests go without asking (from v1.2).
    var webAlways: Bool?
    var autoEdit: AutoEdit?
    /// How freely the model works (from v1.2's harness): planning only, asking before each edit
    /// and command, or editing unasked.
    var mode: Mode?
    /// The project's allowlist as the chat writes it: "edit:docs/*.md", "git:stage". Nil while no
    /// folder is connected, or for a chat that keeps none.
    var allowRules: [String]?
    /// The context window asked for: "auto", "32k" up to "1m", or "max".
    var contextMode: String?
    /// Whether the model may use its local tools: files, Git and the web.
    var tools: Bool?
    /// Whether the model thinks before it answers.
    var thinking: Bool?
    /// The reply's token limit: nil is Auto in a chat that reports its settings (`isComplete`).
    var replyLimit: Int?
    var temperature: Double?
    /// Whether the working folder takes edits: false for one connected read-only.
    var writable: Bool?
    /// Whether a folder is connected at all: false for a chat started without one, whose file
    /// tools, auto-edit and allowlist do nothing until `/dir` connects one.
    var hasFolder: Bool?
    /// The largest context window the model takes, in tokens.
    var maxContext: Int?
    /// Paths in the project that always ask before an edit, beyond the built-in ones (AGENTS.md,
    /// manifests, CI), which no allowlist rule or auto-edit passes.
    var protectedPaths: [String]?
    /// What the folder holds: "code", "writing" or "mixed", so the copy fits a writer or a coder.
    var workspaceKind: String?
    /// The folder holds writing, such as a vault or Markdown notes, rather than code.
    var isWriting: Bool { workspaceKind == "writing" }
    /// What the chat's CLI supports, from the integration spec's capability list.
    var capabilities: Set<String>?
    /// The folder's locks, for a chat that reports them (`status-locks`).
    var locks: [LineLock]?

    /// Whether the chat's CLI reports `capability`, such as `direct-locks-write`.
    func can(_ capability: String) -> Bool { capabilities?.contains(capability) == true }

    enum Web: String, Hashable, Codable, Sendable { case off, ask, always }

    enum AutoEdit: String, Hashable, Codable, Sendable {
        case off, chat = "session", project
    }

    enum Mode: String, Hashable, Codable, Sendable {
        case plan, ask, autoEdit = "auto-edit"
    }

    /// The mode, or for a chat that reports only auto-edit, Ask or Auto-edit from it.
    var shownMode: Mode? { mode ?? autoEdit.map { $0 == .off ? .ask : .autoEdit } }

    /// The web as one choice: off, asking before each request, or not asking.
    var webAccess: Web? {
        guard let web else { return nil }
        return !web ? .off : webAlways == true ? .always : .ask
    }

    /// Whether the chat reports all its settings (v1.2): then a missing reply limit means Auto,
    /// and missing rules mean no folder.
    var isComplete: Bool { contextMode != nil }

    /// `report`'s values over these where it has them. A complete report's limit and rules count
    /// even when missing, since then that's what they say.
    func updated(with report: ChatSettings) -> ChatSettings {
        var next = self
        next.web = report.web ?? web
        next.webAlways = report.webAlways ?? webAlways
        next.autoEdit = report.autoEdit ?? autoEdit
        next.mode = report.mode ?? mode
        next.contextMode = report.contextMode ?? contextMode
        next.tools = report.tools ?? tools
        next.thinking = report.thinking ?? thinking
        next.temperature = report.temperature ?? temperature
        next.writable = report.writable ?? writable
        next.hasFolder = report.hasFolder ?? hasFolder
        next.maxContext = report.maxContext ?? maxContext
        next.protectedPaths = report.protectedPaths ?? protectedPaths
        next.workspaceKind = report.workspaceKind ?? workspaceKind
        next.capabilities = report.capabilities ?? capabilities
        next.locks = report.locks ?? locks
        next.allowRules = report.isComplete ? report.allowRules : report.allowRules ?? allowRules
        next.replyLimit = report.isComplete ? report.replyLimit : report.replyLimit ?? replyLimit
        return next
    }

    /// A temperature to the tenth the chat takes it in, so a slider's 0.30000000000000004 and a
    /// report's 0.30000001 read as the same 0.3.
    static func rounded(_ t: Double) -> Double { (t * 10).rounded() / 10 }

    /// The context sizes a chat takes, as `/context` names them, with their labels and sizes.
    static let contextModes: [(mode: String, label: String, tokens: Int?)] = [
        ("auto", "Auto", nil), ("32k", "32K", 32_768), ("64k", "64K", 65_536), ("128k", "128K", 131_072),
        ("256k", "256K", 262_144), ("1m", "1M", 1_048_576), ("max", "Max", nil),
    ]

    /// The sizes this model takes: none past its largest window, which Max already names.
    var contextChoices: [(mode: String, label: String, tokens: Int?)] {
        Self.contextModes.filter { choice in
            guard let tokens = choice.tokens, let maxContext else { return true }
            return tokens < maxContext || choice.mode == contextMode
        }
    }

    /// A size as `/context` names it: the chat reports one it was given as tokens ("65536").
    static func contextMode(reported: String) -> String {
        guard let tokens = Int(reported) else { return reported }
        return contextModes.first { $0.tokens == tokens }?.mode ?? reported
    }

    /// Reply limits to pick from; others are typed.
    static let replyLimits = [2048, 4096, 8192, 16384]

    /// "4K" for 4096, "1.5K" for 1536, "900" under a thousand.
    static func tokens(_ n: Int) -> String {
        guard n >= 1000 else { return "\(n)" }
        let k = Double(n) / 1024
        return k == k.rounded() ? "\(Int(k))K" : String(format: "%.1fK", k)
    }

    /// Why a typed rule can't go on the allowlist, as the chat would say it, before sending it.
    static func ruleProblem(_ rule: String) -> String? {
        let lower = rule.trimmingCharacters(in: .whitespaces).lowercased()
        if lower.hasPrefix("run:") { return runProblem(String(lower.dropFirst(4))) }
        guard lower.hasPrefix("git:") else { return nil }
        if ["git:commit", "git:checkout", "git:discard", "git:stash"].contains(lower) {
            return "\(lower) always asks, so it can't be allowed."
        }
        return ["git:stage", "git:unstage", "git:*"].contains(lower) ? nil : "Git rules are git:stage, git:unstage and git:*."
    }

    /// The commands the chat never runs unasked, caught before it's asked: a wildcard, shell
    /// syntax, or a runner alone, which would run any script. The chat checks the rest.
    private static func runProblem(_ command: String) -> String? {
        let words = command.split(whereSeparator: \.isWhitespace)
        guard let first = words.first else { return "Name a command after run:, such as run:swift test." }
        if command.contains("*") { return "run: takes a command, not a wildcard, such as run:swift test or run:pytest." }
        if command.contains(where: { ";&|<>`$()'\"\\".contains($0) }) { return "Commands with shell syntax always ask, so they can't be allowed." }
        if words.count == 1, Self.runners.contains(String(first)) { return "\(first) alone would run anything. Name what it runs, such as run:\(first == "git" ? "git status" : "\(first) -m pytest")." }
        return nil
    }

    private static let runners: Set<String> = [
        "python", "python3", "node", "deno", "bun", "ruby", "perl", "php", "git", "sh", "bash", "zsh", "fish",
        "npm", "npx", "yarn", "pnpm",
    ]
}

/// A setting changed from Swarm: shown at once, then sent as the chat's command.
enum ChatSettingChange: Equatable, Sendable {
    case web(ChatSettings.Web)
    case autoEdit(ChatSettings.AutoEdit)
    case mode(ChatSettings.Mode)
    case allow(String)
    case disallow(String)
    case clearAllowList
    case protect(String)
    case unprotect(String)
    case clearProtected
    case context(String)
    case compact
    case tools(Bool)
    case thinking(Bool)
    case replyLimit(Int?)
    case temperature(Double)

    /// The settings as they read once the chat has made the change.
    func apply(to s: inout ChatSettings) {
        switch self {
        case .web(let access):
            // Off keeps the always choice: the chat holds it for when web is back on.
            s.web = access != .off
            if access != .off { s.webAlways = access == .always }
        case .autoEdit(let scope):
            s.autoEdit = scope
            if s.mode != nil { s.mode = scope == .off ? .ask : .autoEdit }
        case .mode(let mode):
            s.mode = mode
            if mode != .autoEdit, s.autoEdit != nil { s.autoEdit = .off }
        case .allow(let rule): s.allowRules = (s.allowRules ?? []) + [rule]
        case .disallow(let rule): s.allowRules = s.allowRules?.filter { $0 != rule }
        case .clearAllowList: s.allowRules = s.allowRules.map { _ in [] }
        case .protect(let path):
            if s.protectedPaths?.contains(path) != true { s.protectedPaths = (s.protectedPaths ?? []) + [path] }
        case .unprotect(let path): s.protectedPaths = s.protectedPaths?.filter { $0 != path }
        case .clearProtected: s.protectedPaths = s.protectedPaths.map { _ in [] }
        case .context(let mode): s.contextMode = mode
        case .compact: break
        case .tools(let on): s.tools = on
        case .thinking(let on): s.thinking = on
        case .replyLimit(let limit): s.replyLimit = limit
        case .temperature(let t): s.temperature = ChatSettings.rounded(t)
        }
    }

    /// Whether `report` shows the change made, given what the chat reported when it was asked:
    /// it reads as the change would have it, or, for a rule, which the chat writes its own way
    /// ("docs/*.md" as "edit:docs/*.md"), the rules moved.
    func isMade(in report: ChatSettings, before: ChatSettings) -> Bool {
        if case .allow = self { return report.allowRules != before.allowRules }
        if case .protect = self { return report.protectedPaths != before.protectedPaths }
        // The mode and auto-edit move together, so each counts made by its own field.
        if case .mode(let mode) = self { return report.mode == mode }
        if case .autoEdit(let scope) = self { return report.autoEdit == scope }
        var made = report
        apply(to: &made)
        return made == report
    }
}

/// A change shown ahead of the chat's report of it, until the report agrees or it's clear the
/// chat won't, so a tap shows at once and the next report doesn't flick it back.
struct PendingSetting: Equatable, Sendable {
    let id = UUID()
    let change: ChatSettingChange
    /// What the chat reported when the change was asked for.
    let before: ChatSettings
    let at: Date

    /// How long a change waits for the chat once it's idle: a command sent mid-reply waits for
    /// the reply to end.
    static let patience: TimeInterval = 6

    /// The reported settings with `pending` over them, in order.
    static func shown(_ reported: ChatSettings, with pending: [PendingSetting]) -> ChatSettings {
        pending.reduce(into: reported) { $1.change.apply(to: &$0) }
    }

    /// The context size still waiting for the chat, as its label. Until it's set, the chat's
    /// window and its reason for it are the old size's.
    static func context(in pending: [PendingSetting], reported: ChatSettings) -> String? {
        let mode = shown(reported, with: pending).contextMode
        guard let mode, mode != reported.contextMode else { return nil }
        return ChatSettings.contextModes.first { $0.mode == mode }?.label ?? mode
    }

    /// The changes still waiting once the chat reports `report`.
    static func waiting(_ pending: [PendingSetting], after report: ChatSettings, working: Bool,
                        now: Date = .now) -> [PendingSetting] {
        pending.filter { p in
            !p.change.isMade(in: report, before: p.before) && (working || now.timeIntervalSince(p.at) < patience)
        }
    }
}

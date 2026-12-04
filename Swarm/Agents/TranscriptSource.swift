import Foundation

/// How a plugin follows a conversation: finds its transcript on the host, parses it,
/// and sends input through the pane.
protocol TranscriptSource: Sendable {
    /// A shell script printing the conversation id, the tmux pane id (or an empty
    /// line) and the transcript path. Prints nothing when there is no live run.
    func locateScript(session: TmuxSession) -> String
    /// A script printing a newer transcript written since `since`, as a command like
    /// /clear may start a new file.
    func newerScript(than path: String, since: Date) -> String?
    @MainActor func makeParser() -> any TranscriptParser

    /// Sent as a typed command rather than pasted as a message.
    func isCommand(_ text: String) -> Bool
    /// The key for a new line in the input box, so messages can be typed instead of
    /// pasted. Nil pastes them, so newlines don't each submit.
    var newlineKey: String? { get }
    var interruptKey: String { get }
    /// The key that steps to the next mode; nil when the agent has no modes.
    var modeKey: String? { get }
    /// The command that switches the model or effort, or nil when there is none.
    func modelCommand(_ model: String) -> String?
    func effortCommand(_ level: String) -> String?
    /// Models and effort levels to offer, by the names the commands take.
    var models: [(name: String, title: String)] { get }
    var effortLevels: [String] { get }
    /// For agents that cycle instead of taking a name: the key for the next effort
    /// level, and the key for the next model.
    var effortCycleKey: String? { get }
    var nextModelKey: String? { get }
    /// The keys that take queued messages back, and how many characters to erase.
    /// Nil when the agent has no queue.
    func recallQueue(length: Int) -> (keys: [String], erase: Int)?

    func usage(conversation: String, on host: Host) async -> SessionUsage?
    /// Every background task in the whole transcript, oldest news first, for the ones
    /// started before the part read.
    func backgroundTasks(in path: String, on host: Host) async -> [(id: String, update: BackgroundTask.Update)]
    func account(on host: Host) async -> AgentAccount?
    func commands(project: String, on host: Host) async -> [SlashCommand]
}

extension TranscriptSource {
    func newerScript(than path: String, since: Date) -> String? { nil }
    /// A single line starting with a slash.
    /// A slash command: `/name`, maybe with arguments. A message that starts with a path, such as
    /// a photo's, isn't one: its first word has more slashes.
    func isCommand(_ text: String) -> Bool {
        guard text.hasPrefix("/"), !text.contains("\n") else { return false }
        let name = text.dropFirst().prefix { !$0.isWhitespace }
        return !name.isEmpty && !name.contains("/")
    }
    var newlineKey: String? { nil }
    var interruptKey: String { "Escape" }
    var modeKey: String? { nil }
    func modelCommand(_ model: String) -> String? { nil }
    func effortCommand(_ level: String) -> String? { nil }
    var models: [(name: String, title: String)] { [] }
    var effortLevels: [String] { [] }
    var effortCycleKey: String? { nil }
    var nextModelKey: String? { nil }
    func recallQueue(length: Int) -> (keys: [String], erase: Int)? { nil }
    func usage(conversation: String, on host: Host) async -> SessionUsage? { nil }
    func backgroundTasks(in path: String, on host: Host) async -> [(id: String, update: BackgroundTask.Update)] { [] }
    func account(on host: Host) async -> AgentAccount? { nil }
    func commands(project: String, on host: Host) async -> [SlashCommand] { [] }
}

/// Reads one transcript line by line into a conversation, keeping whatever state the
/// format needs between lines.
@MainActor
protocol TranscriptParser: AnyObject {
    func ingest(_ line: Data, into conversation: TranscriptBuilder)
}

/// The conversation a transcript parser writes into, item by item.
@MainActor
protocol TranscriptBuilder: AnyObject {
    /// Reading older history, which must not settle a pending message or replace a
    /// newer plan.
    var readingHistory: Bool { get }
    /// When the line being read was recorded: the items it makes take this time.
    func lineDate(_ date: Date?)
    func title(_ title: String)
    /// A user message; settles the pending copy sent from the app.
    func user(_ text: String, images: [Data], id: String)
    /// The file a pasted image came from. An image sent alone arrives with no text to
    /// match, so its path is what settles the pending copy.
    func imageSource(_ path: String)
    func assistant(_ text: String, id: String)
    func tool(_ call: ToolCall, id: String)
    func toolResult(of toolID: String, text: String, isError: Bool)
    func toolImages(of toolID: String, _ images: [Data])
    func event(_ text: String, id: String)
    func summary(_ text: String, id: String)
    func skill(_ name: String, _ body: String, id: String)
    func report(_ text: String, id: String)
    func plan(_ todos: [Todo])
    /// The folder the agent's relative paths are relative to.
    func workingDirectory(_ path: String)
    /// News of a background task: started, its details, or finished.
    func backgroundTask(_ id: String, _ update: BackgroundTask.Update)
    /// The model, effort and permissions the transcript records, for agents whose screen doesn't show them.
    func settings(model: String?, effort: String?, permissions: String?)
}

extension TranscriptBuilder {
    func imageSource(_ path: String) {}
    func toolImages(of toolID: String, _ images: [Data]) {}
    func workingDirectory(_ path: String) {}
    func backgroundTask(_ id: String, _ update: BackgroundTask.Update) {}
    func settings(model: String?, effort: String?, permissions: String?) {}
}

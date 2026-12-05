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
    func makeParser() -> any TranscriptParser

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

/// Reads one transcript line by line into a builder, keeping whatever state the format
/// needs between lines. Used by one reader at a time, off the main actor.
protocol TranscriptParser: AnyObject {
    func ingest(_ line: Data, into conversation: TranscriptBuilder)
}

/// What a transcript parser writes into, item by item.
protocol TranscriptBuilder: AnyObject {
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

/// One call a parser made, recorded off the main actor and played into the conversation on it.
enum TranscriptEvent: @unchecked Sendable {
    case lineDate(Date?)
    case title(String)
    case user(String, images: [Data], id: String)
    case imageSource(String)
    case assistant(String, id: String)
    case tool(ToolCall, id: String)
    case toolResult(String, text: String, isError: Bool)
    case toolImages(String, [Data])
    case event(String, id: String)
    case summary(String, id: String)
    case skill(String, String, id: String)
    case report(String, id: String)
    case plan([Todo])
    case workingDirectory(String)
    case backgroundTask(String, BackgroundTask.Update)
    case settings(model: String?, effort: String?, permissions: String?)
}

/// A builder that only records, so parsing, JSON decoding and image base64 run off the main actor.
final class TranscriptRecorder: TranscriptBuilder {
    private(set) var events: [TranscriptEvent] = []

    /// The events `parser` makes of the whole lines in `data`.
    static func events(of data: Data, with parser: any TranscriptParser) -> [TranscriptEvent] {
        let recorder = TranscriptRecorder()
        for line in data.split(separator: 0x0A) { parser.ingest(Data(line), into: recorder) }
        return recorder.events
    }

    func lineDate(_ date: Date?) { events.append(.lineDate(date)) }
    func title(_ title: String) { events.append(.title(title)) }
    func user(_ text: String, images: [Data], id: String) { events.append(.user(text, images: images, id: id)) }
    func imageSource(_ path: String) { events.append(.imageSource(path)) }
    func assistant(_ text: String, id: String) { events.append(.assistant(text, id: id)) }
    func tool(_ call: ToolCall, id: String) { events.append(.tool(call, id: id)) }
    func toolResult(of toolID: String, text: String, isError: Bool) { events.append(.toolResult(toolID, text: text, isError: isError)) }
    func toolImages(of toolID: String, _ images: [Data]) { events.append(.toolImages(toolID, images)) }
    func event(_ text: String, id: String) { events.append(.event(text, id: id)) }
    func summary(_ text: String, id: String) { events.append(.summary(text, id: id)) }
    func skill(_ name: String, _ body: String, id: String) { events.append(.skill(name, body, id: id)) }
    func report(_ text: String, id: String) { events.append(.report(text, id: id)) }
    func plan(_ todos: [Todo]) { events.append(.plan(todos)) }
    func workingDirectory(_ path: String) { events.append(.workingDirectory(path)) }
    func backgroundTask(_ id: String, _ update: BackgroundTask.Update) { events.append(.backgroundTask(id, update)) }
    func settings(model: String?, effort: String?, permissions: String?) {
        events.append(.settings(model: model, effort: effort, permissions: permissions))
    }
}

/// Parses a conversation's transcript off the main actor. Owns the live parser, whose state
/// carries from one read to the next; earlier history gets a parser of its own.
actor TranscriptReader {
    private let source: any TranscriptSource
    private let parser: any TranscriptParser

    init(source: any TranscriptSource) {
        self.source = source
        parser = source.makeParser()
    }

    /// The new whole lines, read with the live parser.
    func parse(_ data: Data) -> [TranscriptEvent] {
        TranscriptRecorder.events(of: data, with: parser)
    }

    /// Lines from before what was read, with a fresh parser.
    func parseHistory(_ data: Data) -> [TranscriptEvent] {
        TranscriptRecorder.events(of: data, with: source.makeParser())
    }
}

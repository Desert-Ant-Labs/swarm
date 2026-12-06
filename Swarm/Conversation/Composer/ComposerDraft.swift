import Foundation

/// The composer's text rules, apart from the view so they can be tested.
enum ComposerDraft {
    /// Long enough that the full-height editor helps.
    static func worthExpanding(_ draft: String) -> Bool {
        draft.filter { $0 == "\n" }.count >= 2 || draft.count > 160
    }

    static func isBlank(_ draft: String) -> Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A saved draft that is the start of the message sent last: saved while it was typed and
    /// written back after it went, it came back on relaunch, and the next message went out joined to it.
    static func isStale(_ saved: String, sent: String?) -> Bool {
        guard let sent, !isBlank(saved) else { return false }
        return sent.hasPrefix(saved.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The draft with `text` quoted at its end, as Markdown, and a blank line to reply under.
    static func quoting(_ text: String, into draft: String) -> String {
        let quote = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        return (draft.isEmpty ? "" : draft.trimmingCharacters(in: .newlines) + "\n\n") + quote + "\n\n"
    }

    /// What's sent: the typed text, then the uploaded images' paths, which the agent reads from disk.
    static func message(_ typed: String, paths: [String]) -> String {
        ([typed.trimmingCharacters(in: .whitespacesAndNewlines)] + paths)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A failed send's text back in the field, before anything typed since.
    static func restoring(_ typed: String, into draft: String) -> String {
        draft.isEmpty ? typed : typed + " " + draft
    }
}

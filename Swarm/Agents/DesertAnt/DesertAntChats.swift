import Foundation

/// A saved chat on the machine, to go on with.
struct PastChat: Identifiable, Equatable, Sendable {
    let id: String
    /// Your first message, which says more than the session's name.
    let title: String
    let folder: String?
    let date: Date?
}

/// The chats `da chat` saved on a machine, read from their transcripts: the CLI lists them only
/// in its terminal.
enum DesertAntChats {
    /// Each chat with a message, newest first, but not one that's open: two chats writing one
    /// file would mix. A pid's older files are past chats too, left behind by `/new`.
    static let listScript = #"""
    procs() { ps -axo "$1" 2>/dev/null || ps -o "$1" 2>/dev/null; }
    live=" $(procs pid=,ppid=,args= | awk '\#(DesertAntTranscripts.isChat) { print $1 }' | tr '\n' ' ') "
    ls -t "$HOME"/.cache/desert-ant/sessions/*/*.jsonl 2>/dev/null | head -n 100 | while IFS= read -r f; do
      p=$(grep -o '"pid":[0-9]*' "$f" 2>/dev/null | tail -n 1 | cut -d: -f2)
      case "$live" in *" ${p:-none} "*) live=$(printf '%s' "$live" | sed "s/ $p / /"); continue ;; esac
      u=$(grep -m 1 '"type":"user"' "$f" | cut -c 1-2000); [ -n "$u" ] || continue
      id=$(basename "$f" .jsonl); echo "@@chat ${id##*_}"
      head -n 1 "$f" | cut -c 1-4000
      printf '%s\n' "$u"
      tail -n 1 "$f" | grep -oE '"timestamp":"[^"]+"' | tail -n 1
    done
    true
    """#

    static func chats(in output: String) -> [PastChat] {
        output.components(separatedBy: "@@chat ").dropFirst().compactMap { part in
            let lines = part.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard lines.count >= 3, let id = lines.first, id.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil,
                  let text = field("text", in: lines[2]) else { return nil }
            let title = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !title.isEmpty else { return nil }
            return PastChat(id: id, title: String(title.prefix(160)), folder: field("cwd", in: lines[1]),
                            date: lines.dropFirst(3).first.flatMap { field("timestamp", in: $0) }.flatMap(HostScan.isoDate))
        }
    }

    /// A string field of a JSON line that may be cut off, up to where it's cut.
    static func field(_ name: String, in line: String) -> String? {
        guard let start = line.range(of: "\"\(name)\":\"")?.upperBound else { return nil }
        var end = start
        var escaped = false
        while end < line.endIndex, escaped || line[end] != "\"" {
            escaped = !escaped && line[end] == "\\"
            end = line.index(after: end)
        }
        var raw = String(line[start..<end])
        // The cut may split an escape, such as \u00e9: drop what's left of it.
        for _ in 0..<7 {
            if let text = try? JSONDecoder().decode(String.self, from: Data("\"\(raw)\"".utf8)) { return text }
            guard !raw.isEmpty else { return nil }
            raw.removeLast()
        }
        return nil
    }
}

extension Conversation {
    /// The machine's saved chats, or nil when it couldn't be asked.
    func pastChats() async -> [PastChat]? {
        #if DEBUG
        if DemoMode.isOn { return DemoMode.pastChats }
        #endif
        let read = RemoteCommand(.script(DesertAntChats.listScript), timeout: 20, retry: .idempotent, parse: DesertAntChats.chats(in:))
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// Goes on with a saved chat in this session, in the folder it worked in.
    func reopen(_ chat: PastChat) async {
        try? await send("/sessions \(chat.id)")
        if let folder = chat.folder, folder != workingFolder { await useWorkingFolder(folder) }
    }
}

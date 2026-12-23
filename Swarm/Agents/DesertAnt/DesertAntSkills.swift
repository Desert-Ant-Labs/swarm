import Foundation

/// A skill of your own for the Desert Ant chat: a Markdown file whose name is its slash command.
struct ChatSkill: Identifiable, Equatable, Sendable {
    let name: String
    let path: String
    /// In the working folder, rather than for every folder.
    let inProject: Bool
    var id: String { path }
}

enum DesertAntSkills {
    /// A skill's name from what was typed, "Release bullets" as `release-bullets`, or nil when it
    /// can't be one: a letter first, then letters, digits, - and _, 32 in all.
    static func name(_ typed: String) -> String? {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while name.hasPrefix("/") { name.removeFirst() }
        name = name.replacing(/\s+/, with: "-")
        return name.wholeMatch(of: /[a-z][a-z0-9_-]{0,31}/) == nil ? nil : name
    }

    /// What a new skill's file starts as.
    static func template(_ name: String) -> String {
        """
        ---
        description: What /\(name) does, in a few words
        category: writing
        arguments: "[@file or notes]"
        ---
        Say here what the chat should do.

        $ARGUMENTS

        """
    }

    private static func folder(_ root: String?) -> String {
        root.map { "\(shellQuoted($0))/.desertant/commands" } ?? "\"$HOME\"/.config/desertant/commands"
    }

    /// Prints each skill's file, the folder's own after a `project` and yours after a `user`.
    static func listScript(root: String) -> String {
        """
        for f in \(folder(root))/*.md; do [ -f "$f" ] && [ ! -L "$f" ] && printf 'project\\t%s\\n' "$f"; done
        for f in \(folder(nil))/*.md; do [ -f "$f" ] && [ ! -L "$f" ] && printf 'user\\t%s\\n' "$f"; done
        true
        """
    }

    static func skills(in out: String) -> [ChatSkill] {
        out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let stem = ((parts[1] as NSString).lastPathComponent as NSString).deletingPathExtension
            return name(stem).map { ChatSkill(name: $0, path: parts[1], inProject: parts[0] == "project") }
        }
    }

    /// Makes the skill's file unless there is one, and prints its path.
    static func createScript(_ name: String, root: String?) -> String {
        """
        d=\(folder(root)); mkdir -p "$d" || exit 1
        f="$d/"\(shellQuoted(name)).md
        [ -e "$f" ] || printf '%s' \(shellQuoted(template(name))) > "$f" || exit 1
        printf '%s\\n' "$f"
        """
    }
}

extension Conversation {
    func skills() async -> [ChatSkill]? {
        guard let root = lockBook?.root else { return nil }
        #if DEBUG
        if DemoMode.isOn { return [ChatSkill(name: "release-bullets", path: root + "/.desertant/commands/release-bullets.md", inProject: true)] }
        #endif
        let read = RemoteCommand(.script(DesertAntSkills.listScript(root: root)), timeout: 10, retry: .idempotent, parse: DesertAntSkills.skills(in:))
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// Makes a skill for the working folder or for every one, and returns its file.
    func makeSkill(_ name: String, inProject: Bool) async throws -> String? {
        guard let root = lockBook?.root else { return nil }
        let make = RemoteCommand(.script(DesertAntSkills.createScript(name, root: inProject ? root : nil)), timeout: 10, retry: .unsent) {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let path = try await ConnectionPool.shared.run(make, on: host)
        refreshCommands()
        return path.isEmpty ? nil : path
    }
}

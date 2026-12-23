import Foundation

/// Where `da` keeps its models, from `da cache --json`, and the drives it could keep them on.
/// Changing it leaves the models already downloaded where they are, and da no longer lists them.
enum DesertAntStorage {
    private static let path = #"export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH""#
    private static let separator = "@@drives"

    /// The drives are what's mounted where the system puts added ones, and can be written to.
    static let readScript = """
        \(path)
        da cache --json 2>/dev/null
        echo '\(separator)'
        room() { df -Pk "$1" 2>/dev/null | tail -n 1 | sed -E 's/.* ([0-9]+) +[0-9]+% .*/\\1/'; }
        echo "@H $(room "$HOME")"
        case $(uname) in
          Darwin) set -- /Volumes/* ;;
          *) set -- /mnt/* /media/*/* /run/media/*/* ;;
        esac
        for v in "$@"; do
          [ -d "$v" ] && [ ! -L "$v" ] && [ -w "$v" ] || continue
          case $(df -Pk "$v" 2>/dev/null | tail -n 1) in *%*" $v") echo "@V $(room "$v") $v" ;; esac
        done
        """

    static let storage = ModelStorage(
        read: RemoteCommand(.script(readScript), timeout: 20, retry: .idempotent, parse: parse),
        use: { folder in
            RemoteCommand(.script("""
                \(path)
                da cache location \(folder.map(shellQuoted) ?? "--default") --json 2>&1; true
                """), timeout: 30, retry: .unsent, parse: problem)
        })

    static func parse(_ output: String) -> ModelLocation? {
        let parts = output.components(separatedBy: separator + "\n")
        guard parts.count == 2, let cache = object(parts[0]), let models = cache["path"] as? String,
              let source = cache["source"] as? String else { return nil }
        var found = ModelLocation(folder: source == "default" ? nil : folder(ofModels: models), isFixed: source == "environment",
                                  free: (cache["freeDiskBytes"] as? NSNumber)?.int64Value,
                                  used: (cache["sizeBytes"] as? NSNumber)?.int64Value ?? 0)
        for line in parts[1].split(separator: "\n") {
            let words = line.split(separator: " ", maxSplits: 2)
            guard words.count > 1, let blocks = Int64(words[1]) else { continue }
            if words[0] == "@H" { found.mainFree = blocks * 1024 }
            if words[0] == "@V", words.count == 3 { found.drives.append(.init(path: String(words[2]), free: blocks * 1024)) }
        }
        // da counts space the system would clear for it, which df leaves out.
        if found.folder == nil { found.mainFree = found.free ?? found.mainFree }
        return found
    }

    /// Nil when da says where the models go now, else its words on why not.
    static func problem(_ output: String) -> String? {
        if object(output)?["path"] is String { return nil }
        let line = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        guard let line else { return "The Desert Ant CLI didn't answer." }
        return line.hasPrefix("Error: ") ? String(line.dropFirst(7)) : line
    }

    /// da keeps them in a folder of its own inside the one chosen.
    private static func folder(ofModels path: String) -> String {
        let ns = path as NSString
        return ns.lastPathComponent == "desert-ant-models" ? ns.deletingLastPathComponent : path
    }

    private static func object(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
}

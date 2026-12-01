import SwiftUI

/// A path shortened to fit: the home folder as `~`, then middle folders folded into `…`,
/// keeping where it starts and as much of its end as there's room for.
struct PathText: View {
    let path: String

    init(_ path: String) { self.path = path }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Self.candidates(path), id: \.self) { Text(verbatim: $0).lineLimit(1) }
            Text(verbatim: (path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
        }
        .help(path)
    }

    /// `/Users/me/…` as `~/…`, for paths under a home folder on macOS or Linux.
    static func homeAbbreviated(_ p: String) -> String {
        let parts = p.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: true)
        guard p.hasPrefix("/"), parts.count >= 2, ["Users", "home"].contains(parts[0]) else { return p }
        return parts.count == 3 ? "~/" + parts[2] : "~"
    }

    /// The path from longest to shortest: whole, then with ever more of the middle folded away.
    static func candidates(_ path: String) -> [String] {
        let short = homeAbbreviated(path)
        let absolute = short.hasPrefix("/")
        let parts = short.split(separator: "/").map(String.init)
        guard parts.count > 2 else { return [short] }
        let head = absolute ? "/" + parts[0] : parts[0]
        var result = [short]
        for keep in stride(from: parts.count - 2, through: 1, by: -1) {
            result.append(head + "/…/" + parts.suffix(keep).joined(separator: "/"))
        }
        result.append("…/" + parts[parts.count - 1])
        return result
    }
}

import Foundation

/// Reads the scan stream (`HostScan.stream`) back into whole scans as its bytes arrive.
/// A scan comes between an `@F~|~token` and an `@E~|~token` line; `@H~|~token` lines say the
/// loop is alive. The token, the loop's pid, keeps a stray line that happens to look like an end
/// from cutting a scan short. An `@=~|~n` line stands for line n of the scan before, so a session
/// that didn't change doesn't send its screen again. Lines are split on bytes, since a chunk can end inside a character.
struct ScanFrames {
    enum Item: Equatable, Sendable {
        /// One scan's output, as `HostScan` parses it.
        case scan(String)
        case heartbeat
    }

    private var pending: [UInt8] = []
    /// The open scan's token and its lines so far.
    private var open: (token: Substring, lines: [String])?
    /// The last whole scan's lines, which the next one points back to.
    private var last: [String] = []

    /// The scans and heartbeats completed by these bytes.
    mutating func feed(_ bytes: some Sequence<UInt8>) -> [Item] {
        pending.append(contentsOf: bytes)
        guard let last = pending.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        let complete = pending[...last]
        pending.removeSubrange(...last)
        var items: [Item] = []
        for raw in complete.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).dropLast() {
            let line = String(decoding: raw, as: UTF8.self)
            if let item = take(line) { items.append(item) }
        }
        return items
    }

    private mutating func take(_ line: String) -> Item? {
        if line.hasPrefix("@F~|~") {
            // A start inside a scan means the last one was cut off: it's dropped.
            open = (line.dropFirst(5), [])
            return nil
        }
        if line.hasPrefix("@E~|~"), let scan = open, line.dropFirst(5) == scan.token {
            open = nil
            last = scan.lines
            return .scan(scan.lines.joined(separator: "\n"))
        }
        if open != nil {
            if line.hasPrefix("@=~|~"), let n = Int(line.dropFirst(5)), last.indices.contains(n - 1) {
                open?.lines.append(last[n - 1])
            } else {
                open?.lines.append(line)
            }
            return nil
        }
        return line.hasPrefix("@H~|~") ? .heartbeat : nil
    }
}

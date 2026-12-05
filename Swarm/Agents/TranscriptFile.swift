import Foundation

/// Whole-line byte ranges of a transcript on its host, read by perl in one round trip.
/// Used over SFTP's 32 KB packets because one line can be most of a megabyte (an image).
enum TranscriptFile {
    private static let readTimeout: Double = 30
    /// Earlier history leaves its images on the host, so a page is mostly text, but a phone's
    /// connection can still be slow.
    private static let historyTimeout: Double = 45

    /// Perl that swaps each large base64 image in `$b`, which starts at file offset `$o`, for a
    /// stand-in naming where its bytes are, so a page of screenshots comes over as text and each
    /// image is fetched when its row shows. Matches only image data: a JSON `"data"` value
    /// (Claude, Pi) or a data URL (Codex).
    private static let standIns = #"$b =~ s{("data":"|;base64,)([A-Za-z0-9+/=]{2000,})(?=")}{$1 . "\#(TranscriptImage.standInPrefix)" . ($o + $-[2]) . ":" . length($2)}ge;"#

    /// The whole lines from byte `start`, about `limit` bytes at most (more when one line is longer), their byte count, and the file's size.
    /// A capped read leaves the rest for the next read, so a big backlog arrives in steps instead of timing out every time.
    /// The byte count comes from the host; UTF-8 transfer keeps it valid.
    static func wholeLines(in path: String, from start: UInt64, limit: UInt64 = 4 << 20, on host: Host) async throws -> (size: UInt64, count: UInt64, data: Data)? {
        let command = read(wholeLinesCommand(path, from: start, to: start + limit), timeout: readTimeout) { out -> (size: UInt64, count: UInt64, data: Data)? in
            let parts = out.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2, let size = UInt64(parts[0]), let count = UInt64(parts[1]) else { return nil }
            let body = parts.count == 3 ? Data(parts[2].utf8) : Data()
            return (size, count, count == 0 ? Data() : body.prefix(Int(count)))
        }
        return try await ConnectionPool.shared.run(command, on: host)
    }

    /// The whole lines before byte `end`: about a window's worth of text, not counting image
    /// data, so a stretch of screenshots still brings messages. Never more than 8 windows read,
    /// and images come as stand-ins, so what's sent is about a window. Returns where the lines
    /// start and the lines.
    static func wholeLines(in path: String, before end: UInt64, window: UInt64, on host: Host) async throws -> (start: UInt64, data: Data)? {
        let command = read(historyCommand(path, before: end, window: window), timeout: historyTimeout) { out -> (start: UInt64, data: Data)? in
            guard let nl = out.firstIndex(of: "\n"), let start = UInt64(out[..<nl]) else { return nil }
            return (start, Data(out[out.index(after: nl)...].utf8))
        }
        return try await ConnectionPool.shared.run(command, on: host)
    }

    /// The whole lines at the end: about a window's worth of text, not counting image data,
    /// so a run of screenshots still brings messages, and never more than 8 windows. Images come
    /// as stand-ins. Returns where the lines start, their byte count in the file and the lines.
    /// A window that is all one line comes back empty.
    static func recentEnd(of path: String, window: UInt64, on host: Host) async throws -> (start: UInt64, count: UInt64, data: Data)? {
        let command = read(recentEndCommand(path, window: window), timeout: readTimeout) { out -> (start: UInt64, count: UInt64, data: Data)? in
            let parts = out.split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false)
            guard parts.count >= 4, UInt64(parts[0]) != nil, let start = UInt64(parts[1]),
                  let count = UInt64(parts[2]), let sent = Int(parts[3]) else { return nil }
            let body = parts.count == 5 ? Data(parts[4].utf8) : Data()
            return (start, count, sent == 0 ? Data() : body.prefix(sent))
        }
        return try await ConnectionPool.shared.run(command, on: host)
    }

    /// `length` bytes from `offset`: an image's base64, left on the host by a stand-in.
    static func bytes(in path: String, at offset: UInt64, length: Int, on host: Host) async throws -> String {
        let command = read(bytesCommand(path, at: offset, length: length), timeout: historyTimeout) { $0 }
        return try await ConnectionPool.shared.run(command, on: host)
    }

    /// Every read here only reads the file, so it is safe to run again on a fresh connection.
    private static func read<Output>(_ line: String, timeout: Double,
                                     parse: @escaping @Sendable (String) -> Output) -> RemoteCommand<Output> {
        RemoteCommand(.line(line), timeout: timeout, retry: .idempotent, parse: parse)
    }

    // MARK: - Commands

    /// The perl behind each read, as the shell line sent to the host.
    static func wholeLinesCommand(_ path: String, from start: UInt64, to end: UInt64) -> String {
        let script = #"my ($f, $o, $e) = @ARGV; open(my $h, "<:raw", $f) or exit 1; my $s = -s $h; $e = $s if $e < 0 || $e > $s; my $b = ""; if ($e > $o) { seek($h, $o, 0); read($h, $b, $e - $o); } my $i = rindex($b, "\n"); while ($i < 0 && $e < $s) { my $n = read($h, my $c, 1048576); last unless $n; $b .= $c; $e += $n; $i = rindex($b, "\n"); } $b = $i < 0 ? "" : substr($b, 0, $i + 1); print "$s\n", length($b), "\n", $b;"#
        return "perl -e \(shellQuoted(script)) \(shellQuoted(path)) \(start) \(end)"
    }

    static func historyCommand(_ path: String, before end: UInt64, window: UInt64) -> String {
        let script = #"my ($f, $e, $w) = @ARGV; open(my $h, "<:raw", $f) or exit 1; my $o = $e; my $b = ""; while (1) { my $n = $o > $w ? $w : $o; $o -= $n; seek($h, $o, 0); read($h, my $c, $n); $b = $c . $b; last if $o == 0; my $i = index($b, "\n"); next if $i < 0 || $i >= length($b) - 1; (my $t = substr($b, $i + 1)) =~ s{[A-Za-z0-9+/=]{2000,}}{}g; if (length($t) >= $w || length($b) >= 8 * $w) { $o += $i + 1; $b = substr($b, $i + 1); last; } } "#
            + standIns + #" print "$o\n", $b;"#
        return "perl -e \(shellQuoted(script)) \(shellQuoted(path)) \(end) \(window)"
    }

    static func recentEndCommand(_ path: String, window: UInt64) -> String {
        let script = #"my ($f, $w) = @ARGV; open(my $h, "<:raw", $f) or exit 1; my $s = -s $h; my $o = $s; my $b = ""; while ($o > 0) { my $n = $o > $w ? $w : $o; $o -= $n; seek($h, $o, 0); read($h, my $c, $n); $b = $c . $b; last if $o == 0; my $i = index($b, "\n"); next if $i < 0; (my $t = substr($b, $i + 1)) =~ s{[A-Za-z0-9+/=]{2000,}}{}g; if (length($t) >= $w || length($b) >= 8 * $w) { $o += $i + 1; $b = substr($b, $i + 1); last; } } my $j = rindex($b, "\n"); $b = $j < 0 ? "" : substr($b, 0, $j + 1); $o = $s if $b eq ""; my $l = length($b); "#
            + standIns + #" print "$s\n$o\n$l\n", length($b), "\n", $b;"#
        return "perl -e \(shellQuoted(script)) \(shellQuoted(path)) \(window)"
    }

    static func bytesCommand(_ path: String, at offset: UInt64, length: Int) -> String {
        let script = #"my ($f, $o, $n) = @ARGV; open(my $h, "<:raw", $f) or exit 1; seek($h, $o, 0); read($h, my $b, $n); print $b;"#
        return "perl -e \(shellQuoted(script)) \(shellQuoted(path)) \(offset) \(length)"
    }
}

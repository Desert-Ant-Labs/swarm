import Foundation

/// Quotes a string for a POSIX shell.
func shellQuoted(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Homebrew's bin folders on PATH, which a non-login ssh shell lacks on a Mac.
let homebrewPATH = "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH"

/// tmux for one-shot commands, cut off after 10 seconds so a hung server can't pile up
/// waiting commands. Uses perl's alarm since macOS has no `timeout`; never for attach.
let tmuxWithTimeout = "perl -e 'alarm shift; exec @ARGV' 10 tmux"

/// Quotes a path but leaves a leading `~` outside the quotes, so the remote shell expands it.
func shellPath(_ path: String) -> String {
    if path == "~" { return "~" }
    if path.hasPrefix("~/") { return "~/" + shellQuoted(String(path.dropFirst(2))) }
    return shellQuoted(path)
}

/// The start of a command run in `folder`: Homebrew on PATH, then into the folder. The path
/// goes through `shellPath`, so a `~` folder expands instead of being looked up literally.
func inFolder(_ folder: String) -> String {
    "export \(homebrewPATH); cd \(shellPath(folder))"
}

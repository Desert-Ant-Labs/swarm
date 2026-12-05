import AppKit
import SwarmHost

/// The host's clipboard for the Swarm app, which shares it both ways while the host's screen is
/// shared: macOS Screen Sharing doesn't pass the clipboard to other VNC clients.
enum Clipboard {
    /// The general pasteboard, or a named one in tests (`SWARM_PASTEBOARD`), so a test run
    /// leaves your clipboard alone.
    private static var pasteboard: NSPasteboard {
        ProcessInfo.processInfo.environment["SWARM_PASTEBOARD"].map { NSPasteboard(name: .init($0)) } ?? .general
    }

    /// Prints each new text copied on this Mac until the app stops reading. What was on the
    /// clipboard before isn't sent: connecting shouldn't replace what you copied on your device.
    static func watch() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let pasteboard = pasteboard
        var count = pasteboard.changeCount
        var beat = Date.distantPast
        let started = Date()
        // A lifetime, so a reader that vanished without closing can't leave this running for good.
        while Date().timeIntervalSince(started) < 6 * 3600 {
            let now = pasteboard.changeCount
            if now != count {
                count = now
                if let text = shareable(pasteboard) { send(ClipboardFrame.text(text)) }
            }
            if Date().timeIntervalSince(beat) >= 15 {
                beat = Date()
                send(ClipboardFrame.heartbeat)
            }
            usleep(300_000)
        }
        exit(0)
    }

    /// Puts the text on standard input on the clipboard, marked as Swarm's so `watch` skips it.
    static func set() -> Never {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let pasteboard = pasteboard
        pasteboard.clearContents()
        pasteboard.setString(String(decoding: data, as: UTF8.self), forType: .string)
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(ClipboardFrame.markerType))
        exit(0)
    }

    /// Plain text, unless Swarm put it there, a password manager marked it private, or it's too big.
    private static func shareable(_ pasteboard: NSPasteboard) -> String? {
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        guard !types.contains(ClipboardFrame.markerType),
              types.isDisjoint(with: ClipboardFrame.privateTypes),
              let text = pasteboard.string(forType: .string),
              !text.isEmpty, text.utf8.count <= ClipboardFrame.maxBytes else { return nil }
        return text
    }

    /// Writes a line, and stops once nobody reads them.
    private static func send(_ line: String) {
        if fputs(line + "\n", stdout) < 0 || fflush(stdout) != 0 { exit(0) }
    }
}

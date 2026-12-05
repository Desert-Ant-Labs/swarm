import Foundation

/// How `swarm clipboard watch` prints the host's clipboard for the Swarm app, one line each:
/// `T <base64 text>` when the text changes, `H` every few seconds so the app can tell a quiet
/// clipboard from a dead connection. The app's `ClipboardSync` reads the same lines.
public enum ClipboardFrame {
    /// Text past this isn't shared: it travels in one command line, which has a limit.
    public static let maxBytes = 200_000
    public static let heartbeat = "H"
    /// Marks text Swarm put on a clipboard, so the side that receives it doesn't send it back.
    public static let markerType = "com.desertant.swarm.clipboard"
    /// What password managers mark a secret with (nspasteboard.org): never shared.
    public static let privateTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    public static func text(_ text: String) -> String { "T " + Data(text.utf8).base64EncodedString() }

    /// The text a line carries; nil for a heartbeat or anything else.
    public static func parse(_ line: Substring) -> String? {
        guard line.hasPrefix("T "), let data = Data(base64Encoded: String(line.dropFirst(2))) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

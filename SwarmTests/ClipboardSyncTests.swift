import Foundation
import Testing
@testable import Swarm

/// The clipboard shared with a host while its screen is shared.
struct ClipboardSyncTests {
    @Test func readsTheHostToolsLines() {
        let text = "héllo ✓\ttabs\nand lines"
        let line = "T " + Data(text.utf8).base64EncodedString()
        #expect(ClipboardSync.parse(Substring(line)) == text)
        #expect(ClipboardSync.parse("H") == nil)
    }

    @Test func setSendsTheTextAsBase64Only() {
        let text = "it's $HOME `whoami` \"quoted\""
        let line = ClipboardSync.set(text).shellLine
        #expect(line.contains(Data(text.utf8).base64EncodedString()))
        #expect(!line.contains("whoami"))
        #expect(line.hasSuffix(#""$HOME/.cache/swarm/bin/swarm" clipboard set"#))
    }
}

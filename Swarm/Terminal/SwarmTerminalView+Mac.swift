import AppKit
import SwiftTerm

/// SwiftTerm's AppKit view, plus image paste: the host can't read this Mac's clipboard over SSH,
/// so the app uploads the image to the host and types its path instead.
final class SwarmTerminalView: TerminalView {
    var onPasteImage: ((PastedImage) -> Void)?
    /// Called on light or dark changes, since the palette uses fixed colors per appearance.
    var onAppearanceChange: (() -> Void)?

    override func paste(_ sender: Any) {
        if Pasteboard.prefersImage, let image = PastedImage.fromPasteboard(), let onPasteImage {
            onPasteImage(image)
            return
        }
        super.paste(sender)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

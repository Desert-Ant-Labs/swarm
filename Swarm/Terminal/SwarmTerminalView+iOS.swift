import UIKit
import SwiftTerm

/// SwiftTerm's view, plus image paste: the host can't read this device's clipboard over SSH,
/// so the app uploads the image to the host and types its path instead.
final class SwarmTerminalView: TerminalView {
    var onPasteImage: ((PastedImage) -> Void)?

    override func paste(_ sender: Any?) {
        if Pasteboard.prefersImage, let image = PastedImage.fromPasteboard(), let onPasteImage {
            onPasteImage(image)
            return
        }
        super.paste(sender)
    }
}

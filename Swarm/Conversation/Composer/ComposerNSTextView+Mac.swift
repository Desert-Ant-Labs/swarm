import AppKit

/// A scroll view without vibrancy: inside Liquid Glass, vibrant dark text blends away on light glass.
final class PlainScrollView: NSScrollView {
    override var allowsVibrancy: Bool { false }
}

/// The composer's NSTextView: pastes images, takes Claude's suggestion, sends on Command-Return, and works the slash-command list.
final class ComposerNSTextView: NSTextView {
    private enum KeyCode {
        static let returnKeys: Set<UInt16> = [36, 76]
    }

    var onPasteImage: ((PastedImage) -> Void)?
    var onSubmit: (() -> Void)?
    var suggestion: String?
    var completion: String?
    var onListKey: ((ComposerListKey) -> Bool)?

    override var allowsVibrancy: Bool { false }

    /// Up, Down and Return go to a list shown over the field before they move the cursor or break the line.
    override func moveUp(_ sender: Any?) { if onListKey?(.up) != true { super.moveUp(sender) } }
    override func moveDown(_ sender: Any?) { if onListKey?(.down) != true { super.moveDown(sender) } }
    override func insertNewline(_ sender: Any?) { if onListKey?(.pick) != true { super.insertNewline(sender) } }

    /// Makes the suggestion the text, with the cursor at its end.
    func acceptSuggestion() -> Bool {
        guard string.isEmpty, let suggestion, !suggestion.isEmpty else { return false }
        string = suggestion
        setSelectedRange(NSRange(location: (suggestion as NSString).length, length: 0))
        didChangeText()
        return true
    }

    /// Tab completes a slash command or takes Claude's suggestion, as in Claude Code.
    override func insertTab(_ sender: Any?) {
        if let completion, !string.isEmpty {
            string = completion
            setSelectedRange(NSRange(location: (completion as NSString).length, length: 0))
            didChangeText()
            return
        }
        if acceptSuggestion() { return }
        super.insertTab(sender)
    }

    /// Command-Return sends; plain Return is a new line.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           KeyCode.returnKeys.contains(event.keyCode), window?.firstResponder === self {
            onSubmit?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    var placeholder = "" { didSet { needsDisplay = true } }
    var placeholderColor = NSColor.placeholderTextColor { didSet { needsDisplay = true } }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let delegate = delegate as? ComposerTextView.Coordinator, !delegate.parent.focused {
            delegate.parent.focused = true
        }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok, let delegate = delegate as? ComposerTextView.Coordinator, delegate.parent.focused {
            delegate.parent.focused = false
        }
        return ok
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? .systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: placeholderColor,
        ]
        let width = bounds.width - textContainerInset.width * 2
        let line = (font ?? .systemFont(ofSize: NSFont.systemFontSize)).boundingRectForFont.height
        (placeholder as NSString).draw(
            with: NSRect(x: textContainerInset.width, y: textContainerInset.height, width: width, height: ceil(line * 2)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    /// Pastes an image with no text alongside (like a screenshot) as an attachment, everything else as text.
    override func paste(_ sender: Any?) {
        if Pasteboard.prefersImage, let image = PastedImage.fromPasteboard(), let onPasteImage {
            onPasteImage(image)
            return
        }
        super.paste(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), Pasteboard.hasImages { return true }
        return super.validateUserInterfaceItem(item)
    }
}

import SwiftUI
import AppKit

/// The composer's text field on the Mac: an NSTextView with the same interface as the iOS one.
/// Grows to `maxLines`, then scrolls; Return makes a new line and Command-Return sends.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var placeholder: String
    var font: NSFont
    var maxLines: Int = 8
    /// Takes all the height offered and scrolls inside it, for the expanded editor.
    var fillsHeight = false
    var onPasteImage: (PastedImage) -> Void
    var onSubmit: () -> Void = {}
    /// Claude's suggested reply, shown as the placeholder; Space or Tab in the empty field accepts it.
    var suggestion: String? = nil
    /// The text Tab completes the draft to: the first matching slash command.
    var completion: String? = nil
    /// The arrow keys and Return for a list shown over the field, such as slash commands. True when the list took the key.
    var onListKey: ((ComposerListKey) -> Bool)? = nil
    /// Ranges to mark, such as personal data, and their color.
    var marks: [NSRange] = []
    var markColor: NSColor = .systemYellow
    /// The app's light or dark mode. SwiftUI's color scheme inside Liquid Glass follows what's behind the glass.
    static var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// System colors resolved for the app's appearance and set as plain colors,
    /// so the text can't come out white on the white composer.
    fileprivate func colors() -> (text: NSColor, dim: NSColor, appearance: NSAppearance?) {
        let appearance = NSAppearance(named: Self.isDark ? .darkAqua : .aqua)
        var text = NSColor.black, dim = NSColor.gray
        appearance?.performAsCurrentDrawingAppearance {
            text = NSColor.labelColor.usingColorSpace(.sRGB) ?? text
            dim = NSColor.tertiaryLabelColor.usingColorSpace(.sRGB) ?? dim
        }
        return (text, dim, appearance)
    }

    fileprivate func highlight(_ view: NSTextView) {
        guard let storage = view.textStorage else { return }
        let c = colors()
        view.appearance = c.appearance
        view.insertionPointColor = c.text
        view.textColor = c.text
        (view as? ComposerNSTextView)?.placeholderColor = c.dim
        MarkdownHighlighter.apply(to: storage, font: font, color: c.text, dim: c.dim)
        for range in marks where NSMaxRange(range) <= storage.length {
            storage.addAttribute(.backgroundColor, value: markColor.withAlphaComponent(0.3), range: range)
        }
        view.typingAttributes = [.font: font, .foregroundColor: c.text]
    }

    /// Uses TextKit 1 from the start: sizing asks for the layout manager, which flips a live
    /// TextKit 2 view to TextKit 1 and can stop its typed text from drawing.
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PlainScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = fillsHeight
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let view = ComposerNSTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        context.coordinator.view = view
        view.font = font
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.placeholder = placeholder
        view.onPasteImage = onPasteImage
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        view.string = text
        highlight(view)
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ComposerNSTextView else { return }
        context.coordinator.parent = self
        view.onPasteImage = onPasteImage
        if view.placeholder != placeholder { view.placeholder = placeholder }
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        // The text size changed: restyle what's typed, and the placeholder it draws in the view's font.
        let resized = view.font != font
        if resized { view.font = font }
        if view.string != text || resized || context.coordinator.dark != Self.isDark || context.coordinator.marks != marks {
            context.coordinator.dark = Self.isDark
            context.coordinator.marks = marks
            if view.string != text { view.string = text }
            highlight(view)
            view.needsDisplay = true
        }
        let isFirst = view.window?.firstResponder === view
        if focused, !isFirst, view.window != nil {
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        } else if !focused, isFirst {
            DispatchQueue.main.async { view.window?.makeFirstResponder(nil) }
        }
    }

    /// Height between one line and `maxLines`, measured on a capped copy: sizing the live container to
    /// trial widths hid the text, and full layout of long pastes stalled typing. The scroller changes after layout.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        if fillsHeight { return CGSize(width: width, height: proposal.height ?? 300) }
        guard let view = scroll.documentView as? NSTextView, let text = view.textStorage else { return nil }
        let enough = min(text.length, 8_000)
        let storage = NSTextStorage(attributedString: text.attributedSubstring(from: NSRange(location: 0, length: enough)))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        var fitted = ceil(layout.usedRect(for: container).height)
        if view.string.isEmpty, let placeholder = (view as? ComposerNSTextView)?.placeholder, !placeholder.isEmpty {
            let box = (placeholder as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin], attributes: [.font: font])
            fitted = max(fitted, min(ceil(box.height), ceil(layout.defaultLineHeight(for: font)) * 2))
        }
        let line = ceil(layout.defaultLineHeight(for: font))
        let height = min(max(fitted, line), line * CGFloat(maxLines))
        let scrolls = fitted > height + 0.5
        if scroll.hasVerticalScroller != scrolls {
            DispatchQueue.main.async { scroll.hasVerticalScroller = scrolls }
        }
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        var dark: Bool?
        var marks: [NSRange] = []
        weak var view: NSTextView?
        private var watch: NSKeyValueObservation?
        init(_ parent: ComposerTextView) {
            self.parent = parent
            super.init()
            watch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, let view = self.view else { return }
                    self.dark = ComposerTextView.isDark
                    self.parent.highlight(view)
                    view.needsDisplay = true
                }
            }
        }

        /// Restyling relays out the text after the view scrolled to the cursor, so it scrolls
        /// there again, or typing past a long code block goes on out of sight.
        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            parent.text = view.string
            if !view.hasMarkedText() { parent.highlight(view) }
            view.enclosingScrollView?.invalidateIntrinsicContentSize()
            DispatchQueue.main.async { view.scrollRangeToVisible(view.selectedRange()) }
        }

        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
            if text == " ", let view = view as? ComposerNSTextView, view.acceptSuggestion() { return false }
            return true
        }

        func textDidBeginEditing(_ note: Notification) {
            if !parent.focused { parent.focused = true }
        }

        func textDidEndEditing(_ note: Notification) {
            if parent.focused { parent.focused = false }
        }
    }
}

/// A scroll view without vibrancy: inside Liquid Glass, vibrant dark text blends away on light glass.
final class PlainScrollView: NSScrollView {
    override var allowsVibrancy: Bool { false }
}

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

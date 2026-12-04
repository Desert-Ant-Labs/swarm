import SwiftUI
import UIKit

/// The composer's text field: a UITextView, because SwiftUI's TextField can't take a pasted image.
/// Grows to `maxLines`, then scrolls; Return makes a new line.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var placeholder: String
    var font: UIFont
    var maxLines: Int = 8
    /// Takes all the height offered and scrolls inside it, for the expanded editor.
    var fillsHeight = false
    var onPasteImage: (PastedImage) -> Void
    /// Command-Return from a hardware keyboard.
    var onSubmit: () -> Void = {}
    /// Claude's suggested reply, shown as the placeholder; a swipe right, Space or Tab in the empty field accepts it.
    var suggestion: String? = nil
    /// The text Tab completes the draft to: the first matching slash command.
    var completion: String? = nil
    /// The arrow keys and Return for a list shown over the field, such as slash commands. True when the list took the key.
    var onListKey: ((ComposerListKey) -> Bool)? = nil
    /// Ranges to mark, such as personal data, and their color.
    var marks: [NSRange] = []
    var markColor: UIColor = .systemYellow

    fileprivate func highlight(_ view: UITextView) {
        MarkdownHighlighter.apply(to: view.textStorage, font: font, color: .label, dim: .tertiaryLabel)
        for range in marks where NSMaxRange(range) <= view.textStorage.length {
            view.textStorage.addAttribute(.backgroundColor, value: markColor.withAlphaComponent(0.3), range: range)
        }
        view.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
    }

    func makeUIView(context: Context) -> ComposerUITextView {
        let view = ComposerUITextView()
        view.delegate = context.coordinator
        view.font = font
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.autocorrectionType = .default
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.placeholder.text = placeholder
        view.placeholder.font = font
        view.onPasteImage = onPasteImage
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        view.text = text
        view.updatePlaceholder()
        highlight(view)
        if fillsHeight { view.isScrollEnabled = true }
        return view
    }

    func updateUIView(_ view: ComposerUITextView, context: Context) {
        context.coordinator.parent = self
        view.onPasteImage = onPasteImage
        if view.placeholder.text != placeholder { view.placeholder.text = placeholder }
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        // The text size changed: restyle what's typed, and the placeholder.
        let resized = view.font != font
        if resized {
            view.font = font
            view.placeholder.font = font
        }
        if view.text != text {
            view.text = text
            view.updatePlaceholder()
            highlight(view)
            context.coordinator.marks = marks
        } else if context.coordinator.marks != marks || resized {
            context.coordinator.marks = marks
            highlight(view)
        }
        if focused, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !focused, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    /// Height between one line and `maxLines`, or the placeholder's height when empty.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: ComposerUITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        if fillsHeight {
            return CGSize(width: width, height: proposal.height ?? 300)
        }
        var fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        if view.text.isEmpty, !view.placeholder.isHidden {
            fitted = max(fitted, view.placeholder.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        }
        let line = font.lineHeight
        let maxHeight = ceil(line * CGFloat(maxLines))
        let height = min(max(fitted, ceil(line)), maxHeight)
        let scrolls = fitted > maxHeight
        if view.isScrollEnabled != scrolls {
            DispatchQueue.main.async { view.isScrollEnabled = scrolls }
        }
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        var marks: [NSRange] = []
        init(_ parent: ComposerTextView) { self.parent = parent }

        /// Restyling relays out the text, so it scrolls back to the cursor, or typing past a
        /// long code block goes on out of sight.
        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            (view as? ComposerUITextView)?.updatePlaceholder()
            if view.markedTextRange == nil { parent.highlight(view) }
            view.invalidateIntrinsicContentSize()
            DispatchQueue.main.async { view.scrollRangeToVisible(view.selectedRange) }
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == " ", let view = view as? ComposerUITextView, view.acceptSuggestion() { return false }
            return true
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            if !parent.focused { parent.focused = true }
        }

        func textViewDidEndEditing(_ view: UITextView) {
            if parent.focused { parent.focused = false }
        }
    }
}

final class ComposerUITextView: UITextView {
    var onPasteImage: ((PastedImage) -> Void)?
    var onSubmit: (() -> Void)?
    var suggestion: String?
    var completion: String?
    var onListKey: ((ComposerListKey) -> Bool)?

    /// Command-Return sends, as in Messages and Mail on iPad; Tab takes Claude's suggestion.
    /// With a hardware keyboard and the slash-command list showing, the arrows and Return work it.
    override var keyCommands: [UIKeyCommand]? {
        let send = UIKeyCommand(title: "Send", action: #selector(submit), input: "\r", modifierFlags: .command)
        send.wantsPriorityOverSystemBehavior = true
        var commands = [send]
        if (text.isEmpty && suggestion != nil) || completion != nil {
            let take = UIKeyCommand(title: "Use Suggestion", action: #selector(takeSuggestion), input: "\t")
            take.wantsPriorityOverSystemBehavior = true
            commands.append(take)
        }
        if completion != nil, onListKey != nil {
            for (input, action) in [(UIKeyCommand.inputUpArrow, #selector(listUp)), (UIKeyCommand.inputDownArrow, #selector(listDown)),
                                    ("\r", #selector(listPick))] {
                let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
                command.wantsPriorityOverSystemBehavior = true
                commands.append(command)
            }
        }
        return commands + (super.keyCommands ?? [])
    }

    @objc private func listUp() { _ = onListKey?(.up) }
    @objc private func listDown() { _ = onListKey?(.down) }
    @objc private func listPick() { if onListKey?(.pick) != true { insertText("\n") } }

    @objc private func takeSuggestion() {
        if let completion, !text.isEmpty {
            text = completion
            selectedRange = NSRange(location: (completion as NSString).length, length: 0)
            delegate?.textViewDidChange?(self)
            return
        }
        _ = acceptSuggestion()
    }

    /// Makes the suggestion the text, with the cursor at its end.
    func acceptSuggestion() -> Bool {
        guard text.isEmpty, let suggestion, !suggestion.isEmpty else { return false }
        text = suggestion
        selectedRange = NSRange(location: (suggestion as NSString).length, length: 0)
        delegate?.textViewDidChange?(self)
        UISelectionFeedbackGenerator().selectionChanged()
        return true
    }

    @objc private func swiped() {
        if acceptSuggestion(), !isFirstResponder { becomeFirstResponder() }
    }

    @objc private func submit() { onSubmit?() }
    let placeholder = UILabel()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholder.textColor = .placeholderText
        placeholder.numberOfLines = 2
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
        swipe.direction = .right
        addGestureRecognizer(swipe)
        NSLayoutConstraint.activate([
            placeholder.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholder.topAnchor.constraint(equalTo: topAnchor),
            placeholder.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func updatePlaceholder() { placeholder.isHidden = !text.isEmpty }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// Pastes an image with no text alongside (like a screenshot) as an attachment, everything else as text.
    override func paste(_ sender: Any?) {
        if Pasteboard.prefersImage, let image = PastedImage.fromPasteboard(), let onPasteImage {
            onPasteImage(image)
            return
        }
        super.paste(sender)
    }
}

import SwiftUI
import UIKit

/// A text file's editor: colored as it's typed, with completions and the keys code needs
/// in a bar over the keyboard. Markdown is written instead: the preview's type in a reading
/// column, live-rendered by `ProseStyler`, with spelling checked.
struct SourceEditor: UIViewRepresentable {
    @Binding var text: String
    let fileName: String
    /// Markdown at this body size, written as prose rather than edited as code.
    var proseSize: CGFloat? = nil
    /// A line (from 1) to put the cursor on and show.
    var focusLine: Int? = nil
    /// Raised to show the find bar: each new value opens it once.
    var findRequest = 0
    /// Prose's commands and marks, kept by the pane so its bar and menus reach the text.
    var editor: EditorController? = nil
    /// Room at the top for the pane's notice, which the text scrolls under.
    var noticeInset: CGFloat = 0
    /// Commands for the selected lines in the text's menu, such as Lock.
    var menuItems: (ClosedRange<Int>) -> [TextMenuItem] = { _ in [] }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = ColumnTextView()
        view.backgroundColor = .clear
        // Quotes and dashes stay straight in both, so the file keeps the characters typed.
        view.smartQuotesType = .no
        view.smartDashesType = .no
        if let look = context.coordinator.look {
            view.font = look.font
            view.column = Space.readable
            view.textContainerInset = UIEdgeInsets(top: Space.l, left: Space.gutter, bottom: Space.xxl, right: Space.gutter)
            view.textContainer.lineFragmentPadding = 0
            view.editor = editor
            editor?.view = view
            (view.textLayoutManager?.textContentManager as? NSTextContentStorage)?.delegate = context.coordinator.display
            view.textLayoutManager?.delegate = context.coordinator.display
            view.addBoxTap()
            if FormatBar.isUsed {
                view.contentInset.bottom = FormatBar.room
                // The bar has Undo, so the keyboard's own row of buttons doesn't stack under it.
                view.inputAssistantItem.leadingBarButtonGroups = []
                view.inputAssistantItem.trailingBarButtonGroups = []
            } else if let editor {
                context.coordinator.formats = EditorKeyboardBar(editor: editor, on: view)
            }
        } else {
            view.font = Theme.gridFont(Theme.monoUI(CodeView.fontSize))
            view.autocorrectionType = .no
            view.autocapitalizationType = .none
            view.spellCheckingType = .no
            view.smartInsertDeleteType = .no
            view.inlinePredictionType = .no
            view.textContainerInset = UIEdgeInsets(top: Space.m, left: Space.m, bottom: Space.m, right: Space.m)
        }
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.isFindInteractionEnabled = true
        view.delegate = context.coordinator
        view.text = text
        if context.coordinator.look == nil {
            context.coordinator.bar.onInsert = { [weak view, weak coordinator = context.coordinator] in
                guard let view else { return }
                coordinator?.insert($0, in: view)
            }
            view.inputAccessoryView = context.coordinator.bar
        }
        context.coordinator.highlight(view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.contentInset.top != noticeInset {
            let atTop = view.contentOffset.y <= -view.adjustedContentInset.top + 1
            view.contentInset.top = noticeInset
            if atTop { view.contentOffset.y = -view.adjustedContentInset.top }
        }
        if view.text != text {
            view.textStorage.replaceChanged(with: text)
            // Undo keeps positions in the old text, which would put words in the wrong place.
            view.undoManager?.removeAllActions()
            context.coordinator.highlight(view)
        }
        if findRequest != context.coordinator.findShown {
            context.coordinator.findShown = findRequest
            if findRequest > 0 { DispatchQueue.main.async { EditorFind.show(in: view) } }
        }
        let look = context.coordinator.look
        if let focusLine, focusLine != context.coordinator.focusedLine {
            context.coordinator.focusedLine = focusLine
            DispatchQueue.main.async {
                if let editor, look != nil { return editor.show(line: focusLine, focus: true) }
                let range = MarkdownBlocks.range(ofLine: focusLine, in: view.text as NSString)
                view.becomeFirstResponder()
                view.selectedRange = NSRange(location: range.location, length: 0)
                view.scrollRangeToVisible(range)
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SourceEditor
        let bar = CodeKeysBar()
        /// Prose's formats on an iPhone's keyboard, in place of code's keys.
        var formats: EditorKeyboardBar?
        var focusedLine: Int?
        var findShown = 0
        private var completions = Completions()
        private var pending: Task<Void, Never>?

        /// Draws bullets and boxes for a list's marks.
        let display = ProseDisplay()
        /// Markdown's look, or nil for code.
        let look: ProseLook?
        /// The text as last styled, so a keystroke restyles only its paragraph.
        private var styled = ""
        /// The paragraph whose marks show, the one with the cursor.
        private var shownParagraph: NSRange?

        init(_ parent: SourceEditor) {
            self.parent = parent
            look = parent.proseSize.map {
                ProseLook(body: $0, text: .label, dim: .tertiaryLabel, secondary: .secondaryLabel,
                          link: Theme.platformColor(Theme.palette.link), codeGround: Theme.platformColor(Theme.palette.surface), rule: .separator, accent: Theme.platformColor(Theme.palette.accent))
            }
        }

        static let paragraph: NSParagraphStyle = {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = CodeView.lineSpacing
            return style
        }()

        /// Return, Delete, Tab and typing over words do more in Markdown.
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText typed: String) -> Bool {
            guard look != nil, let view = view as? ColumnTextView, !view.applying, view.markedTextRange == nil,
                  view.undoManager?.isUndoing != true, view.undoManager?.isRedoing != true,
                  let edit = MarkdownEdits.instead(of: typed, in: range, view.text as NSString, selection: view.selectedRange) else { return true }
            view.apply(edit)
            return false
        }

        func textView(_ view: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let items = parent.menuItems(EditorController.lines(of: range, in: view.text as NSString))
            guard !items.isEmpty else { return nil }
            let own = items.map { item in
                UIAction(title: item.title, image: UIImage(systemName: item.symbol)) { _ in item.action() }
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: own)] + suggestedActions)
        }

        func textViewDidBeginEditing(_ view: UITextView) { parent.editor?.changed() }
        func textViewDidEndEditing(_ view: UITextView) { parent.editor?.changed() }
        func scrollViewDidScroll(_ view: UIScrollView) { parent.editor?.place() }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            if let look {
                defer { parent.editor?.changed() }
                // Styled at once, so a heading or a bold word takes its look as the mark is typed.
                guard view.markedTextRange == nil else { return }
                let text = view.text ?? ""
                ProseStyler.style(view.textStorage, range: ProseStyler.restyleRange(from: styled, to: text),
                                  active: view.selectedRange, look: look)
                styled = text
                shownParagraph = (text as NSString).paragraphRange(for: view.selectedRange)
                typing(view, look)
                return
            }
            pending?.cancel()
            pending = Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self, let view else { return }
                self.highlight(view)
            }
            suggest(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard let look else { return suggest(view) }
            showMarks(view, look)
            parent.editor?.changed()
        }

        /// Shows the marks of the paragraph the cursor moved to and folds the last one's away.
        private func showMarks(_ view: UITextView, _ look: ProseLook) {
            guard view.markedTextRange == nil, (view.text ?? "") == styled else { return }
            shownParagraph = ProseStyler.moveMarks(view.textStorage, from: shownParagraph, to: view.selectedRange, look: look)
        }

        private func typing(_ view: UITextView, _ look: ProseLook) {
            let para = NSMutableParagraphStyle()
            para.lineSpacing = look.lineSpacing
            view.typingAttributes = [.font: look.font, .foregroundColor: look.text, .paragraphStyle: para]
        }

        func highlight(_ view: UITextView) {
            if let look {
                let text = view.text ?? ""
                ProseStyler.style(view.textStorage, active: view.isFirstResponder ? view.selectedRange : nil, look: look)
                styled = text
                shownParagraph = view.isFirstResponder ? (text as NSString).paragraphRange(for: view.selectedRange) : nil
                typing(view, look)
                return
            }
            let storage = view.textStorage
            let text = view.text ?? ""
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: UIColor.label, range: full)
            storage.addAttribute(.paragraphStyle, value: Self.paragraph, range: full)
            for (range, color) in CodeHighlighter.spans(text, fileName: parent.fileName)
            where NSMaxRange(range) <= storage.length {
                storage.addAttribute(.foregroundColor, value: UIColor(color), range: range)
            }
            storage.endEditing()
            view.typingAttributes[.foregroundColor] = UIColor.label
            view.typingAttributes[.paragraphStyle] = Self.paragraph
            completions.update(text: text, fileName: parent.fileName)
        }

        private func suggest(_ view: UITextView) {
            let selection = view.selectedRange
            guard selection.length == 0,
                  let range = Completions.prefixRange(in: view.text as NSString, at: selection.location) else {
                bar.show([], replacing: nil)
                return
            }
            let prefix = (view.text as NSString).substring(with: range)
            bar.show(completions.matches(for: prefix, limit: 3), replacing: range)
        }

        /// A completion replaces the word typed so far; a key goes in at the cursor.
        func insert(_ item: CodeKeysBar.Item, in view: UITextView) {
            switch item {
            case .completion(let word, let range):
                guard NSMaxRange(range) <= (view.text as NSString).length,
                      let start = view.position(from: view.beginningOfDocument, offset: range.location),
                      let end = view.position(from: start, offset: range.length),
                      let textRange = view.textRange(from: start, to: end) else { return }
                view.replace(textRange, withText: word)
            case .key(let key):
                view.insertText(key)
            }
        }
    }
}

/// The bar over the keyboard: completions for the word being typed, otherwise the keys
/// code needs that the keyboard hides.
final class CodeKeysBar: UIInputView {
    enum Item { case completion(String, NSRange), key(String) }
    var onInsert: ((Item) -> Void)?
    private let stack = UIStackView()
    private let scroll = UIScrollView()
    private static let keys = ["\t", "{", "}", "(", ")", "[", "]", "<", ">", "\"", "'", "=", ":", ";", "/", "-", "_", "$", "#", "|", "&", "!"]

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 44), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 44),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        show([], replacing: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ words: [String], replacing range: NSRange?) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let range, !words.isEmpty {
            for word in words { stack.addArrangedSubview(button(word, bold: true) { [weak self] in self?.onInsert?(.completion(word, range)) }) }
        } else {
            for key in Self.keys {
                stack.addArrangedSubview(button(key == "\t" ? "⇥" : key, bold: false) { [weak self] in self?.onInsert?(.key(key)) })
            }
        }
    }

    private func button(_ title: String, bold: Bool, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: bold ? 14 : 12, bottom: 6, trailing: bold ? 14 : 12)
        var attributes = AttributeContainer()
        attributes.font = bold ? Theme.monoUI(15, bold: true) : Theme.monoUI(16)
        config.attributedTitle = AttributedString(title, attributes: attributes)
        config.baseForegroundColor = .label
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = title == "⇥" ? "Tab" : title
        return button
    }
}

/// The find bar of the file editor that has the keyboard: ⌘F opens it there and searches the
/// conversation everywhere else.
@MainActor
enum EditorFind {
    static func show(in view: UITextView) {
        view.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// Opens the find bar of the focused file editor; false when no editor has the keyboard.
    static func showInFocusedEditor() -> Bool {
        guard let view = Keyboard.focused as? UITextView, view.isFindInteractionEnabled else { return false }
        show(in: view)
        return true
    }
}

/// A text view that keeps its lines to a reading column, centered when the view is wider.
final class ColumnTextView: UITextView, UIGestureRecognizerDelegate {
    /// The widest a line gets, or nil for the full width.
    var column: CGFloat?
    /// Set for prose, whose keyboard shortcuts go to it.
    weak var editor: EditorController?
    /// While a command's change goes in, so it isn't taken for typing.
    private(set) var applying = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let column else { return }
        let side = max(Space.gutter, ((bounds.width - column) / 2).rounded())
        if textContainerInset.left != side {
            textContainerInset.left = side
            textContainerInset.right = side
        }
        editor?.place()
    }

    // MARK: Boxes

    /// A tap on a task's box ticks it, without bringing up the keyboard.
    func addBoxTap() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapBox(_:)))
        tap.delegate = self
        tap.name = Self.boxTap
        addGestureRecognizer(tap)
    }

    private static let boxTap = "swarm.box"

    private func boxEdit(at point: CGPoint) -> TextEdit? {
        guard let position = closestPosition(to: point) else { return nil }
        // Near the line's text start only, so a tap past a short line's end doesn't count.
        let caret = caretRect(for: position)
        guard abs(caret.midX - point.x) < 24, abs(caret.midY - point.y) < 24 else { return nil }
        return MarkdownEdits.toggleBox(at: offset(from: beginningOfDocument, to: position), in: text as NSString, selection: selectedRange)
    }

    @objc private func tapBox(_ tap: UITapGestureRecognizer) {
        guard let edit = boxEdit(at: tap.location(in: self)) else { return }
        Haptics.selection()
        apply(edit)
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture.name == Self.boxTap else {
            // The text's own taps leave a box to the one above.
            if gesture is UITapGestureRecognizer, editor != nil, boxEdit(at: gesture.location(in: self)) != nil { return false }
            return super.gestureRecognizerShouldBegin(gesture)
        }
        return boxEdit(at: gesture.location(in: self)) != nil
    }

    // MARK: Shortcuts

    /// Ahead of the app's own, such as ⌘K for another session, while the cursor is in the text.
    override var keyCommands: [UIKeyCommand]? {
        guard editor != nil else { return super.keyCommands }
        var keys = EditorShortcut.all.enumerated().map { index, s in
            var flags: UIKeyModifierFlags = .command
            if s.shift { flags.insert(.shift) }
            if s.option { flags.insert(.alternate) }
            return key(s.key, flags, index)
        }
        keys.append(key("\t", .shift, -1))
        keys.append(key(UIKeyCommand.inputUpArrow, [.command, .control], -2))
        keys.append(key(UIKeyCommand.inputDownArrow, [.command, .control], -3))
        return keys + (super.keyCommands ?? [])
    }

    private func key(_ input: String, _ flags: UIKeyModifierFlags, _ index: Int) -> UIKeyCommand {
        let command = UIKeyCommand(title: "", action: #selector(format(_:)), input: input, modifierFlags: flags, propertyList: index)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func format(_ sender: UIKeyCommand) {
        guard let index = sender.propertyList as? Int else { return }
        switch index {
        case -1: editor?.perform(.outdent)
        case -2: editor?.perform(.moveUp)
        case -3: editor?.perform(.moveDown)
        default: editor?.perform(EditorShortcut.all[index].command)
        }
    }

    /// Makes a command's change as one undo.
    func apply(_ edit: TextEdit) {
        guard let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length),
              let range = textRange(from: start, to: end) else { return }
        applying = true
        replace(range, withText: edit.text)
        applying = false
        selectedRange = edit.selection
        delegate?.textViewDidChange?(self)
    }
}

extension ColumnTextView: EditingView {
    var plain: String { text ?? "" }
    var cursor: NSRange { selectedRange }
    var isEditing: Bool { isFirstResponder }
    var editorUndo: UndoManager? { undoManager }
    var textLayout: NSTextLayoutManager? { textLayoutManager }
    var textOrigin: CGPoint {
        // From the safe area's corner, where the pane lays out what it draws beside the text.
        CGPoint(x: textContainerInset.left - contentOffset.x, y: textContainerInset.top - contentOffset.y - safeAreaInsets.top)
    }
    func select(_ range: NSRange, focus: Bool) {
        if focus, !isFirstResponder { becomeFirstResponder() }
        selectedRange = range
    }
    func scroll(toTextY y: CGFloat) {
        layoutIfNeeded()
        let top = -adjustedContentInset.top
        let end = max(top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        setContentOffset(CGPoint(x: contentOffset.x, y: min(max(y + textContainerInset.top, top), end)), animated: false)
    }
}

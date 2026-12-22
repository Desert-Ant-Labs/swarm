import SwiftUI
import UIKit

/// A text file's editor: colored as it's typed, with completions and the keys code needs
/// in a bar over the keyboard.
struct SourceEditor: UIViewRepresentable {
    @Binding var text: String
    let fileName: String
    /// A line (from 1) to put the cursor on and show.
    var focusLine: Int? = nil
    /// Raised to show the find bar: each new value opens it once.
    var findRequest = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = Theme.gridFont(Theme.monoUI(CodeView.fontSize))
        view.backgroundColor = .clear
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.inlinePredictionType = .no
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.isFindInteractionEnabled = true
        view.textContainerInset = UIEdgeInsets(top: Space.m, left: Space.m, bottom: Space.m, right: Space.m)
        view.delegate = context.coordinator
        view.text = text
        context.coordinator.bar.onInsert = { [weak view, weak coordinator = context.coordinator] in
            guard let view else { return }
            coordinator?.insert($0, in: view)
        }
        view.inputAccessoryView = context.coordinator.bar
        context.coordinator.highlight(view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            view.textStorage.replaceChanged(with: text)
            context.coordinator.highlight(view)
        }
        if findRequest != context.coordinator.findShown {
            context.coordinator.findShown = findRequest
            if findRequest > 0 { DispatchQueue.main.async { EditorFind.show(in: view) } }
        }
        if let focusLine, focusLine != context.coordinator.focusedLine {
            context.coordinator.focusedLine = focusLine
            DispatchQueue.main.async {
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
        var focusedLine: Int?
        var findShown = 0
        private var completions = Completions()
        private var pending: Task<Void, Never>?

        init(_ parent: SourceEditor) { self.parent = parent }

        static let paragraph: NSParagraphStyle = {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = CodeView.lineSpacing
            return style
        }()

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            pending?.cancel()
            pending = Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self, let view else { return }
                self.highlight(view)
            }
            suggest(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) { suggest(view) }

        func highlight(_ view: UITextView) {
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

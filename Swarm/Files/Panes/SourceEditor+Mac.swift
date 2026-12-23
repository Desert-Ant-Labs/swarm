import SwiftUI
import AppKit

/// A text file's editor: colored as it's typed, with the system's completion list for the
/// word being typed. Markdown is written instead: the preview's type in a reading column,
/// live-rendered by `ProseStyler`, with spelling checked.
struct SourceEditor: NSViewRepresentable {
    @Binding var text: String
    let fileName: String
    /// Markdown at this body size, written as prose rather than edited as code.
    var proseSize: CGFloat? = nil
    /// A line (from 1) to put the cursor on and show.
    var focusLine: Int? = nil
    /// Raised to show the find bar: each new value opens it once.
    var findRequest = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        // Quotes and dashes stay straight in both, so the file keeps the characters typed.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        if let look = context.coordinator.look {
            view.font = look.font
            view.isContinuousSpellCheckingEnabled = true
            view.isGrammarCheckingEnabled = true
            view.textContainerInset = NSSize(width: Space.gutter, height: Space.l)
            view.textContainer?.lineFragmentPadding = 0
            view.postsFrameChangedNotifications = true
            context.coordinator.observeWidth(of: view)
        } else {
            view.font = Theme.gridFont(Theme.monoUI(CodeView.fontSize))
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isGrammarCheckingEnabled = false
            view.textContainerInset = NSSize(width: Space.m, height: Space.m)
        }
        view.textColor = .labelColor
        view.insertionPointColor = .labelColor
        view.delegate = context.coordinator
        view.string = text
        context.coordinator.highlight(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text {
            view.textStorage?.replaceChanged(with: text)
            view.undoManager?.removeAllActions()
            context.coordinator.highlight(view)
        }
        if findRequest != context.coordinator.findShown {
            context.coordinator.findShown = findRequest
            if findRequest > 0 { DispatchQueue.main.async { EditorFind.show(in: view) } }
        }
        if let focusLine, focusLine != context.coordinator.focusedLine {
            context.coordinator.focusedLine = focusLine
            DispatchQueue.main.async {
                let range = MarkdownBlocks.range(ofLine: focusLine, in: view.string as NSString)
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: range.location, length: 0))
                view.scrollRangeToVisible(range)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SourceEditor
        private var completions = Completions()
        var focusedLine: Int?
        var findShown = 0
        private var pending: Task<Void, Never>?
        private var completing = false
        private var lastLength = 0

        /// Markdown's look, or nil for code.
        let look: ProseLook?
        /// The text as last styled, so a keystroke restyles only its paragraph.
        private var styled = ""
        /// The paragraph whose marks show, the one with the cursor.
        private var shownParagraph: NSRange?
        private var widthObserver: NSObjectProtocol?

        init(_ parent: SourceEditor) {
            self.parent = parent
            look = parent.proseSize.map {
                ProseLook(body: $0, text: .labelColor, dim: .tertiaryLabelColor, secondary: .secondaryLabelColor,
                          link: Theme.platformColor(Theme.palette.link), codeGround: Theme.platformColor(Theme.palette.surface))
            }
        }

        /// Keeps the lines to a reading column, centered when the editor is wider.
        func observeWidth(of view: NSTextView) {
            widthObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view,
                                                                   queue: .main) { [weak view] _ in
                MainActor.assumeIsolated { view.map(Self.center) }
            }
            Self.center(view)
        }

        private static func center(_ view: NSTextView) {
            let side = max(Space.gutter, ((view.frame.width - Space.readable) / 2).rounded())
            if view.textContainerInset.width != side { view.textContainerInset.width = side }
        }

        static let paragraph: NSParagraphStyle = {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = CodeView.lineSpacing
            return style
        }()

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            parent.text = view.string
            if let look, let storage = view.textStorage {
                // Styled at once, so a heading or a bold word takes its look as the mark is typed.
                guard !view.hasMarkedText() else { return }
                let text = view.string
                ProseStyler.style(storage, range: ProseStyler.restyleRange(from: styled, to: text),
                                  active: view.selectedRange(), look: look)
                styled = text
                shownParagraph = (text as NSString).paragraphRange(for: view.selectedRange())
                typing(view, look)
                return
            }
            pending?.cancel()
            pending = Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self, let view else { return }
                self.highlight(view)
            }
            // Offer completions while a word grows by typing, not while deleting or completing.
            let grew = view.string.utf16.count > lastLength
            lastLength = view.string.utf16.count
            guard grew, !completing, view.selectedRange().length == 0,
                  let range = Completions.prefixRange(in: view.string as NSString, at: view.selectedRange().location),
                  range.length >= 3,
                  !completions.matches(for: (view.string as NSString).substring(with: range), limit: 1).isEmpty else { return }
            completing = true
            view.complete(nil)
            completing = false
        }

        func textView(_ view: NSTextView, completions words: [String], forPartialWordRange range: NSRange,
                      indexOfSelectedItem index: UnsafeMutablePointer<Int>?) -> [String] {
            index?.pointee = -1
            return completions.matches(for: (view.string as NSString).substring(with: range), limit: 12)
        }

        func textViewDidChangeSelection(_ note: Notification) {
            guard let look, let view = note.object as? NSTextView, let storage = view.textStorage,
                  !view.hasMarkedText(), view.string == styled else { return }
            let ns = view.string as NSString
            let now = ns.paragraphRange(for: view.selectedRange())
            guard now != shownParagraph else { return }
            let before = shownParagraph.flatMap { NSMaxRange($0) <= ns.length ? $0 : nil }
            shownParagraph = now
            ProseStyler.style(storage, range: before.map { NSUnionRange($0, now) } ?? now, active: view.selectedRange(), look: look)
        }

        private func typing(_ view: NSTextView, _ look: ProseLook) {
            let para = NSMutableParagraphStyle()
            para.lineSpacing = look.lineSpacing
            view.typingAttributes = [.font: look.font, .foregroundColor: look.text, .paragraphStyle: para]
        }

        func highlight(_ view: NSTextView) {
            guard let storage = view.textStorage else { return }
            if let look {
                let focused = view.window?.firstResponder === view
                ProseStyler.style(storage, active: focused ? view.selectedRange() : nil, look: look)
                styled = view.string
                shownParagraph = focused ? (view.string as NSString).paragraphRange(for: view.selectedRange()) : nil
                typing(view, look)
                return
            }
            let text = view.string
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
            storage.addAttribute(.paragraphStyle, value: Self.paragraph, range: full)
            for (range, color) in CodeHighlighter.spans(text, fileName: parent.fileName)
            where NSMaxRange(range) <= storage.length {
                storage.addAttribute(.foregroundColor, value: NSColor(color), range: range)
            }
            storage.endEditing()
            view.typingAttributes[.foregroundColor] = NSColor.labelColor
            view.typingAttributes[.paragraphStyle] = Self.paragraph
            lastLength = storage.length
            completions.update(text: text, fileName: parent.fileName)
        }
    }
}

/// The find bar of the file editor that has the keyboard: ⌘F opens it there and searches the
/// conversation everywhere else.
@MainActor
enum EditorFind {
    static func show(in view: NSTextView) {
        view.window?.makeFirstResponder(view)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        view.performFindPanelAction(item)
    }

    /// Opens the find bar of the focused file editor; false when no editor has the keyboard.
    static func showInFocusedEditor() -> Bool {
        guard let view = NSApp.keyWindow?.firstResponder as? NSTextView, view.usesFindBar else { return false }
        show(in: view)
        return true
    }
}

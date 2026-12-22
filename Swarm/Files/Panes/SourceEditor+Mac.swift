import SwiftUI
import AppKit

/// A text file's editor: colored as it's typed, with the system's completion list for the
/// word being typed.
struct SourceEditor: NSViewRepresentable {
    @Binding var text: String
    let fileName: String
    /// A line (from 1) to put the cursor on and show.
    var focusLine: Int? = nil
    /// Raised to show the find bar: each new value opens it once.
    var findRequest = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.font = Theme.gridFont(Theme.monoUI(CodeView.fontSize))
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = NSSize(width: Space.m, height: Space.m)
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

        init(_ parent: SourceEditor) { self.parent = parent }

        static let paragraph: NSParagraphStyle = {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = CodeView.lineSpacing
            return style
        }()

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            parent.text = view.string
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

        func highlight(_ view: NSTextView) {
            guard let storage = view.textStorage else { return }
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

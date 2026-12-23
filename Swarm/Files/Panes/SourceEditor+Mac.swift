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
    /// Prose's commands and marks, kept by the pane so its bar and menus reach the text.
    var editor: EditorController? = nil
    /// Room at the top for what the pane lays over it, which the text scrolls under.
    var topInset: CGFloat = 0
    /// Commands for the selected lines in the text's menu, such as Lock.
    var menuItems: (ClosedRange<Int>) -> [TextMenuItem] = { _ in [] }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = ProseTextView(usingTextLayoutManager: true)
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = view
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
            view.editor = editor
            editor?.view = view
            view.textContentStorage?.delegate = context.coordinator.display
            view.textLayoutManager?.delegate = context.coordinator.display
            scroll.contentView.postsBoundsChangedNotifications = true
            context.coordinator.observeScroll(of: scroll.contentView)
            scroll.automaticallyAdjustsContentInsets = false
            scroll.contentInsets.bottom = FormatBar.room
        } else {
            view.font = Theme.gridFont(Theme.monoUI(CodeView.fontSize))
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isGrammarCheckingEnabled = false
            view.textContainerInset = NSSize(width: Space.m, height: Space.m)
        }
        view.textColor = context.coordinator.look?.text ?? .labelColor
        view.insertionPointColor = .labelColor
        view.delegate = context.coordinator
        view.string = text
        context.coordinator.highlight(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if scroll.contentInsets.top != topInset {
            let atTop = scroll.contentView.bounds.minY <= -scroll.contentInsets.top + 1
            scroll.contentInsets.top = topInset
            if atTop { scroll.contentView.scroll(to: NSPoint(x: 0, y: -topInset)) }
        }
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
                if let editor, view is ProseTextView, proseSize != nil { return editor.show(line: focusLine, focus: true) }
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

        /// Draws bullets and boxes for a list's marks.
        let display = ProseDisplay()
        /// Markdown's look, or nil for code.
        let look: ProseLook?
        /// The text as last styled, so a keystroke restyles only its paragraph.
        private var styled = ""
        /// The paragraph whose marks show, the one with the cursor.
        private var shownParagraph: NSRange?
        private var widthObserver: NSObjectProtocol?
        private var scrollObserver: NSObjectProtocol?

        init(_ parent: SourceEditor) {
            self.parent = parent
            look = parent.proseSize.map {
                ProseLook(body: $0, text: .textColor, dim: .tertiaryLabelColor, secondary: .secondaryLabelColor,
                          link: Theme.platformColor(Theme.palette.link), codeGround: Theme.platformColor(Theme.palette.surface), rule: .separatorColor, accent: Theme.platformColor(Theme.palette.accent))
            }
        }

        /// Keeps the lines to a reading column, centered when the editor is wider.
        func observeWidth(of view: NSTextView) {
            widthObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view,
                                                                   queue: .main) { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    view.map(Self.center)
                    self?.parent.editor?.changed()
                }
            }
            Self.center(view)
        }

        /// Moves the marks with the text as it scrolls.
        func observeScroll(of clip: NSClipView) {
            scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip,
                                                                    queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.parent.editor?.place() }
            }
        }

        /// Return, Delete, Tab and typing over words do more in Markdown.
        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString typed: String?) -> Bool {
            guard look != nil, let view = view as? ProseTextView, let typed, !view.applying, !view.hasMarkedText(),
                  view.undoManager?.isUndoing != true, view.undoManager?.isRedoing != true,
                  let edit = MarkdownEdits.instead(of: typed, in: range, view.string as NSString, selection: view.selectedRange()) else { return true }
            view.apply(edit)
            return false
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard look != nil, selector == #selector(NSResponder.insertBacktab(_:)) else { return false }
            parent.editor?.perform(.outdent)
            return true
        }

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            let selection = view.selectedRange()
            let at = selection.length > 0 ? selection : NSRange(location: min(charIndex, (view.string as NSString).length), length: 0)
            let items = parent.menuItems(EditorController.lines(of: at, in: view.string as NSString))
            guard !items.isEmpty else { return menu }
            for (index, item) in items.enumerated() {
                let entry = ActionItem(item)
                menu.insertItem(entry, at: index)
            }
            menu.insertItem(.separator(), at: items.count)
            return menu
        }

        func textDidBeginEditing(_ note: Notification) { parent.editor?.changed() }
        func textDidEndEditing(_ note: Notification) { parent.editor?.changed() }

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
                defer { parent.editor?.changed() }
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
            defer { if look != nil { parent.editor?.changed() } }
            guard let look, let view = note.object as? NSTextView, let storage = view.textStorage,
                  !view.hasMarkedText(), view.string == styled else { return }
            shownParagraph = ProseStyler.moveMarks(storage, from: shownParagraph, to: view.selectedRange(), look: look)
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

/// A menu item that runs one of the editor's own commands.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ item: TextMenuItem) {
        run = item.action
        super.init(title: item.title, action: #selector(choose), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func choose() { run() }
}

/// The editor's text view: takes the formatting shortcuts, and changes its text as one undo.
final class ProseTextView: NSTextView {
    /// Set for prose, whose keyboard shortcuts go to it.
    weak var editor: EditorController?
    /// While a command's change goes in, so it isn't taken for typing.
    private(set) var applying = false

    /// The marks are placed by the laid out text, which there is none of until now.
    override func layout() {
        super.layout()
        editor?.changed()
    }

    /// Ahead of the app's menus, such as ⌘K for another session, while the cursor is in the text.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == [.command, .control], let key = event.specialKey {
            if key == .upArrow { editor.perform(.moveUp); return true }
            if key == .downArrow { editor.perform(.moveDown); return true }
        }
        // The key itself, since Shift and Option change the character it types.
        let key = event.characters(byApplyingModifiers: [])?.lowercased()
        guard let match = EditorShortcut.all.first(where: { s in
            s.key == key && flags.contains(.command) && !flags.contains(.control)
                && flags.contains(.shift) == s.shift && flags.contains(.option) == s.option
        }) else { return super.performKeyEquivalent(with: event) }
        editor.perform(match.command)
        return true
    }

    /// A click on a task's box ticks it.
    override func mouseDown(with event: NSEvent) {
        if editor != nil, event.clickCount == 1 {
            let point = convert(event.locationInWindow, from: nil)
            let index = characterIndexForInsertion(at: point)
            if let edit = MarkdownEdits.toggleBox(at: index, in: string as NSString, selection: selectedRange()),
               let frame = textLayoutManager?.frame(of: edit.range, always: true),
               point.y >= frame.minY + textContainerOrigin.y, point.y <= frame.maxY + textContainerOrigin.y {
                return apply(edit)
            }
        }
        super.mouseDown(with: event)
    }

    /// Makes a command's change as one undo.
    func apply(_ edit: TextEdit) {
        applying = true
        defer { applying = false }
        breakUndoCoalescing()
        guard shouldChangeText(in: edit.range, replacementString: edit.text) else { return }
        textStorage?.replaceCharacters(in: edit.range, with: edit.text)
        setSelectedRange(edit.selection)
        didChangeText()
        breakUndoCoalescing()
        scrollRangeToVisible(edit.selection)
    }
}

extension ProseTextView: EditingView {
    var plain: String { string }
    var cursor: NSRange { selectedRange() }
    var isEditing: Bool { window?.firstResponder === self }
    var editorUndo: UndoManager? { undoManager }
    var textLayout: NSTextLayoutManager? { textLayoutManager }
    var textOrigin: CGPoint {
        let shown = enclosingScrollView?.contentView.bounds.origin ?? .zero
        return CGPoint(x: textContainerOrigin.x - shown.x, y: textContainerOrigin.y - shown.y)
    }
    func select(_ range: NSRange, focus: Bool) {
        if focus { window?.makeFirstResponder(self) }
        setSelectedRange(range)
    }
    func scroll(toTextY y: CGFloat) {
        guard let scroll = enclosingScrollView else { return }
        let end = max(0, frame.height + scroll.contentInsets.bottom - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(y + textContainerOrigin.y, 0), end)))
        scroll.reflectScrolledClipView(scroll.contentView)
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

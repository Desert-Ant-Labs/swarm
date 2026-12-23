import SwiftUI
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A run of lines the editor marks behind the text: a lock, or lines a chat just changed.
struct EditorMark: Identifiable, Equatable {
    enum Kind: Equatable { case lock(LineLock), change }
    let lines: ClosedRange<Int>
    let kind: Kind

    var id: String {
        switch kind {
        case .lock(let lock): lock.id
        case .change: "change \(lines.lowerBound)"
        }
    }
}

/// What the editor's controller needs of a platform's text view.
@MainActor
protocol EditingView: AnyObject {
    var plain: String { get }
    var cursor: NSRange { get }
    var isEditing: Bool { get }
    var editorUndo: UndoManager? { get }
    var textLayout: NSTextLayoutManager? { get }
    /// Where the text container starts, from the visible area's top left corner.
    var textOrigin: CGPoint { get }
    /// Makes the change as if typed: one undo, styled at once, reported to the text's owner.
    func apply(_ edit: TextEdit)
    func select(_ range: NSRange, focus: Bool)
    /// Scrolls so `y`, from the text container's top, is at the top of the visible area.
    func scroll(toTextY y: CGFloat)
}

/// The Markdown editor as its bar and menus see it: what the selection's format is, what can be
/// undone, where its marks are drawn, and the commands. One per open file; the text view feeds it.
@MainActor
@Observable
final class EditorController {
    private(set) var active: Set<MarkdownCommand> = []
    private(set) var focused = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// The words selected, 0 with only a cursor.
    private(set) var selectedWords = 0
    /// Each mark's place in the visible area, while it's in it.
    private(set) var frames: [String: CGRect] = [:]

    @ObservationIgnored weak var view: (any EditingView)?
    @ObservationIgnored private var marks: [(id: String, range: NSRange)] = []
    @ObservationIgnored private var pending = false

    // MARK: Commands

    func perform(_ command: MarkdownCommand) {
        guard let view, let edit = MarkdownEdits.edit(command, in: view.plain as NSString, selection: view.cursor) else { return }
        view.apply(edit)
        view.select(edit.selection, focus: true)
        #if os(iOS)
        Haptics.selection()
        #endif
    }

    func undo() { view?.editorUndo?.undo(); changed() }
    func redo() { view?.editorUndo?.redo(); changed() }

    /// Puts the cursor on a line (from 1) with the line at the top, as going from the preview to
    /// the editor at the same place does.
    func show(line: Int, focus: Bool) {
        guard let view else { return }
        let range = MarkdownBlocks.range(ofLine: line, in: view.plain as NSString)
        view.select(NSRange(location: range.location, length: 0), focus: focus)
        guard line > 1, let frame = view.textLayout?.frame(of: range, always: true) else { return }
        view.scroll(toTextY: frame.minY - Space.l)
    }

    /// The line at the top of the visible area, from 1.
    var topLine: Int? {
        guard let view, let layout = view.textLayout, let content = layout.textContentManager else { return nil }
        let y = max(0, -view.textOrigin.y) + Space.l
        guard let fragment = layout.textLayoutFragment(for: CGPoint(x: 0, y: y)) else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        let ns = view.plain as NSString
        guard offset != NSNotFound, offset <= ns.length else { return nil }
        return ns.substring(to: offset).utf16.count { $0 == 10 } + 1
    }

    /// The lines the selection touches, from 1.
    var selectedLines: ClosedRange<Int>? {
        guard let view else { return nil }
        return Self.lines(of: view.cursor, in: view.plain as NSString)
    }

    static func lines(of selection: NSRange, in ns: NSString) -> ClosedRange<Int> {
        let all = MarkdownEdits.lines(ns, selection)
        let first = ns.substring(to: all[0].location).utf16.count { $0 == 10 } + 1
        return first...(first + all.count - 1)
    }

    // MARK: From the text view

    /// The text, the selection or the focus changed. Read once per pass of the run loop, since a
    /// keystroke reports several of them, some while SwiftUI is updating.
    func changed() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            pending = false
            read()
        }
    }

    private func read() {
        guard let view else { return }
        let ns = view.plain as NSString, cursor = view.cursor
        guard NSMaxRange(cursor) <= ns.length else { return }
        set(\.active, MarkdownEdits.active(in: ns, selection: cursor))
        set(\.focused, view.isEditing)
        set(\.canUndo, view.editorUndo?.canUndo ?? false)
        set(\.canRedo, view.editorUndo?.canRedo ?? false)
        set(\.selectedWords, cursor.length == 0 ? 0 : TextStats.words(in: ns.substring(with: cursor)))
        place()
    }

    /// Takes the marks to draw, by their lines in the text now.
    func mark(_ new: [EditorMark]) {
        guard let ns = view.map({ $0.plain as NSString }) else { return }
        marks = new.map { mark in
            let first = MarkdownBlocks.range(ofLine: mark.lines.lowerBound, in: ns)
            let last = MarkdownBlocks.range(ofLine: mark.lines.upperBound, in: ns)
            return (mark.id, NSUnionRange(first, last))
        }
        changed()
    }

    /// Finds where the marks are now, on a scroll, an edit or a new width.
    func place() {
        guard !marks.isEmpty, let view, let layout = view.textLayout else { return set(\.frames, [:]) }
        let origin = view.textOrigin
        var found: [String: CGRect] = [:]
        for mark in marks {
            found[mark.id] = layout.frame(of: mark.range)?.offsetBy(dx: origin.x, dy: origin.y)
        }
        set(\.frames, found)
    }

    private func set<T: Equatable>(_ key: ReferenceWritableKeyPath<EditorController, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }
}

extension NSTextLayoutManager {
    /// The box around a range of the text, across the column, in the text container; nil when
    /// it's off the screen, unless it's asked for `always`, which lays the text out up to it.
    func frame(of range: NSRange, always: Bool = false) -> CGRect? {
        guard let content = textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let text = NSTextRange(location: start, end: end) else { return nil }
        if !always {
            guard let viewport = textViewportLayoutController.viewportRange,
                  viewport.intersects(text) || viewport.contains(start) else { return nil }
        }
        ensureLayout(for: text)
        var box = CGRect.null
        enumerateTextSegments(in: text, type: .standard, options: [.rangeNotRequired]) { _, frame, _, _ in
            box = box.union(frame)
            return true
        }
        guard !box.isNull else { return nil }
        return CGRect(x: 0, y: box.minY, width: textContainer?.size.width ?? box.maxX, height: box.height)
    }
}

extension MarkdownEdits {
    /// What a change about to be made to the text should be instead, for the keys that do more in
    /// Markdown: Return, Delete and Tab in lists, a mark typed over words, an address pasted over
    /// them. Nil makes the change as it is.
    static func instead(of typed: String, in range: NSRange, _ ns: NSString, selection: NSRange) -> TextEdit? {
        switch typed {
        case "\n": return range == selection ? newline(in: ns, selection: selection) : nil
        case "\t": return edit(.indent, in: ns, selection: selection)
        case "":
            guard range.length == 1, selection.length == 0, NSMaxRange(range) == selection.location else { return nil }
            return backspace(in: ns, selection: selection)
        default:
            guard range == selection else { return nil }
            return typed.count == 1 ? wrap(typed, in: ns, selection: selection) : paste(typed, in: ns, selection: selection)
        }
    }
}

/// A formatting command's name, symbol and keys, the same in the bar, the menus and on a keyboard.
struct EditorShortcut {
    let command: MarkdownCommand
    let key: String
    var shift = false
    var option = false
    var control = false

    /// The keys other editors use: ⌘B, ⌘I and ⌘K, and with Shift 6 to 9 for the lists and quote.
    static let all: [EditorShortcut] = [
        .init(command: .bold, key: "b"), .init(command: .italic, key: "i"), .init(command: .link, key: "k"),
        .init(command: .strike, key: "x", shift: true), .init(command: .code, key: "c", shift: true),
        .init(command: .tasks, key: "6", shift: true), .init(command: .numbers, key: "7", shift: true),
        .init(command: .bullets, key: "8", shift: true), .init(command: .quote, key: "9", shift: true),
        .init(command: .check, key: "u", shift: true),
        .init(command: .heading(0), key: "0", option: true), .init(command: .heading(1), key: "1", option: true),
        .init(command: .heading(2), key: "2", option: true), .init(command: .heading(3), key: "3", option: true),
        .init(command: .indent, key: "]"), .init(command: .outdent, key: "["),
    ]
}

extension MarkdownCommand {
    var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Strikethrough"
        case .code: "Code"
        case .link: "Link"
        case .heading(0): "Body"
        case .heading(1): "Title"
        case .heading(2): "Heading"
        case .heading(3): "Subheading"
        case .heading(let n): "Heading \(n)"
        case .bullets: "Bulleted List"
        case .numbers: "Numbered List"
        case .tasks: "Checklist"
        case .quote: "Quote"
        case .codeBlock: "Code Block"
        case .divider: "Divider"
        case .indent: "Indent"
        case .outdent: "Outdent"
        case .check: "Check Off"
        case .moveUp: "Move Line Up"
        case .moveDown: "Move Line Down"
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .strike: "strikethrough"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .link: "link"
        case .heading: "textformat.size"
        case .bullets: "list.bullet"
        case .numbers: "list.number"
        case .tasks: "checklist"
        case .quote: "text.quote"
        case .codeBlock: "curlybraces"
        case .divider: "minus"
        case .indent: "increase.indent"
        case .outdent: "decrease.indent"
        case .check: "checkmark.circle"
        case .moveUp: "arrow.up"
        case .moveDown: "arrow.down"
        }
    }
}

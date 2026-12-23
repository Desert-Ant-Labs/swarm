#if os(iOS)
import UIKit

/// The formats on a toolbar over an iPhone's keyboard; an iPad has `FormatBar`. UIKit's own, since
/// SwiftUI's keyboard toolbar only shows for SwiftUI's fields.
@MainActor
final class EditorKeyboardBar {
    private let editor: EditorController
    private var formats: [(command: MarkdownCommand, item: UIBarButtonItem)] = []
    private lazy var undo = item("Undo", "arrow.uturn.backward") { $0.undo() }

    init(editor: EditorController, on view: UITextView) {
        self.editor = editor
        formats = [.bold, .italic, .tasks, .bullets].map { command in
            (command, item(command.title, command.symbol) { $0.perform(command) })
        }
        let menu = UIBarButtonItem(title: "Format", image: UIImage(systemName: "textformat"), menu: UIMenu(children: [
            // Built as it opens, so its checks are the selection's.
            UIDeferredMenuElement.uncached { [weak editor] in $0(editor.map(Self.menu) ?? []) },
        ]))
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.items = [menu] + formats.map(\.item) + [.flexibleSpace(), undo]
        bar.tintColor = Theme.platformColor(Theme.palette.accent)
        bar.sizeToFit()
        view.inputAccessoryView = bar
        follow()
    }

    /// Keeps the buttons on for the formats at the cursor.
    private func follow() {
        withObservationTracking {
            for (command, item) in formats { item.isSelected = editor.active.contains(command) }
            undo.isEnabled = editor.canUndo
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func item(_ title: String, _ symbol: String, action: @escaping @MainActor (EditorController) -> Void) -> UIBarButtonItem {
        UIBarButtonItem(title: title, image: UIImage(systemName: symbol), primaryAction: UIAction(title: title, image: UIImage(systemName: symbol)) { [weak editor] _ in
            if let editor { action(editor) }
        })
    }

    private static func menu(_ editor: EditorController) -> [UIMenuElement] {
        FormatMenuItems.sections.map { commands in
            UIMenu(options: .displayInline, children: commands.map { command in
                UIAction(title: command.title, image: UIImage(systemName: command.symbol),
                         state: editor.active.contains(command) ? .on : .off) { [weak editor] _ in editor?.perform(command) }
            })
        }
    }
}
#endif

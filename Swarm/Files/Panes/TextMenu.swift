import SwiftUI
#if os(macOS)
import AppKit
#endif

/// One command in a text block's menu.
struct TextMenuItem {
    let title: String
    let symbol: String
    let action: () -> Void
}

extension View {
    /// A menu for selectable text. On the Mac a right-click on selectable text opens the
    /// system's text menu, not a SwiftUI one, so a view over the text takes right-clicks
    /// alone and offers Copy, for the selection, above these.
    func textMenu(_ items: [TextMenuItem]) -> some View {
        #if os(macOS)
        overlay { RightClickMenu(items: items) }
        #else
        contextMenu {
            ForEach(items.indices, id: \.self) { i in
                Button(items[i].title, systemImage: items[i].symbol, action: items[i].action)
            }
        }
        #endif
    }
}

#if os(macOS)
private struct RightClickMenu: NSViewRepresentable {
    let items: [TextMenuItem]

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.items = items }

    final class Catcher: NSView {
        var items: [TextMenuItem] = []
        private var actions: [() -> Void] = []

        /// Only right-clicks land here; every other click goes through to the text.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let secondary = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return secondary ? super.hitTest(point) : nil
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
            copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            menu.addItem(copy)
            menu.addItem(.separator())
            actions = items.map(\.action)
            for (i, item) in items.enumerated() {
                let entry = NSMenuItem(title: item.title, action: #selector(run(_:)), keyEquivalent: "")
                entry.target = self
                entry.tag = i
                entry.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
                menu.addItem(entry)
            }
            return menu
        }

        @objc private func run(_ sender: NSMenuItem) {
            if actions.indices.contains(sender.tag) { actions[sender.tag]() }
        }
    }
}
#endif

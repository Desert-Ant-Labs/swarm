import SwiftUI

/// One command in a text block's menu.
struct TextMenuItem {
    let title: String
    let symbol: String
    let action: () -> Void
}

extension View {
    /// A menu for selectable text, through `menu`: on the Mac it opens ahead of the system's text
    /// menu, with Copy for a selection above these, and below any menu inside the text, such as an image's.
    func textMenu(_ items: [TextMenuItem]) -> some View {
        menu { items.map { MenuAction($0.title, symbol: $0.symbol, action: $0.action) } }
    }
}

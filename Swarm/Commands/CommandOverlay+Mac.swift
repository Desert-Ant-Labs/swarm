import SwiftUI

/// The command panel on the Mac: a card at the top of the window, shown and gone at once, as
/// Spotlight is. A sheet slid down as it opened and up again before a command ran. A click
/// anywhere else closes it. On Liquid Glass, so the window shows through it, as in Spotlight.
struct CommandOverlay: View {
    @Environment(WindowState.self) private var window

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { window.showCommands = false }
            CommandPanel()
                .clipShape(.rect(cornerRadius: Radius.l))
                .glassEffect(.regular, in: .rect(cornerRadius: Radius.l))
                .padding(.top, Space.xl)
        }
    }
}

import SwiftUI

/// Shown when the terminal detached or lost its connection, with a way to reconnect.
/// A shell outside tmux can't be reattached, so for one it offers a new shell.
struct TerminalEndedCard: View {
    let error: String?
    var isShell = false
    let reconnect: () -> Void

    var body: some View {
        VStack(spacing: Space.m) {
            Image(systemName: error == nil ? "rectangle.portrait.and.arrow.right" : "wifi.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(error != nil ? "Disconnected" : isShell ? "Shell Ended" : "Detached").font(.headline)
            if let error { Text(error).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            Spacer().frame(height: Space.xs)
            Button {
                reconnect()
            } label: {
                Label(isShell ? "New Shell" : error == nil ? "Attach Again" : "Reconnect", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Theme.onAccent)
            .tint(Theme.accent)
            .keyboardShortcut(.return, modifiers: [])
        }
        .padding(Space.xxl)
        .frame(maxWidth: 340)
        .glassEffect(in: .rect(cornerRadius: Radius.l))
    
    }
}

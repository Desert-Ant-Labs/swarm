import SwiftUI

/// The agent needs you in a way Swarm can't turn into buttons: the terminal's last lines and a button to answer there.
struct WaitingCard: View {
    let agent: String
    let lines: [String]
    let openTerminal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Label("\(agent) needs you", systemImage: "hand.raised")
                .font(ChatStyle.font(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.attention)
            Text(lines.joined(separator: "\n"))
                .mono(ChatStyle.zoomed(12))
                .foregroundStyle(.secondary)
                .lineLimit(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled).selectableTextTint()
            Button(action: openTerminal) {
                Label("Answer in Terminal", systemImage: "apple.terminal")
            }
            .buttonStyle(PrimaryCardButtonStyle())
        }
        .padding(ChatStyle.space(Space.l))
        .background(Theme.surface, in: .rect(cornerRadius: Radius.l, style: .continuous))
    }
}

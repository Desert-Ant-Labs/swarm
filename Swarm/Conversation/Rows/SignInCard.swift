import SwiftUI

/// The agent asks you to sign in: what it says, then the one step it's waiting on
/// (open the page with its code, paste the code back, or start signing in).
struct SignInCard: View {
    let signIn: AgentSignIn
    let enterCode: (String) -> Void
    let run: (String) -> Void
    let openTerminal: () -> Void
    @State private var code = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Label(signIn.message, systemImage: "person.badge.key")
                .font(ChatStyle.font(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.attention)
                .fixedSize(horizontal: false, vertical: true)
            if let one = signIn.code {
                Text(one)
                    .mono(ChatStyle.zoomed(20))
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, ChatStyle.space(Space.s))
                    .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: Radius.m, style: .continuous))
                    .copiesOnTap(one)
            }
            if let url = signIn.url {
                primary("Open Sign-In Page", symbol: "safari") { openURL(url) }
            }
            if signIn.asksForCode {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    TextField("Paste the code", text: $code)
                        .textFieldStyle(.plain)
                        .mono(ChatStyle.zoomed(14))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit(submit)
                        .padding(.horizontal, ChatStyle.space(Space.m))
                        .padding(.vertical, ChatStyle.space(Space.sm))
                        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: Radius.m, style: .continuous))
                    Button("Enter", action: submit)
                        .font(ChatStyle.font(.subheadline, weight: .semibold))
                        .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } else if signIn.url == nil, let command = signIn.command {
                primary(command == "/logout" ? "Log Out" : "Sign In", symbol: "person.badge.key") { run(command) }
            }
            Button(action: openTerminal) {
                Label("Open Terminal", systemImage: "apple.terminal")
                    .font(ChatStyle.font(.footnote, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .padding(ChatStyle.space(Space.l))
        .background(Theme.surface, in: .rect(cornerRadius: Radius.l, style: .continuous))
    }

    private func submit() {
        let c = code
        code = ""
        enterCode(c)
    }

    private func primary(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(PrimaryCardButtonStyle())
    }
}

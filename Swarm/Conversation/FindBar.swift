import SwiftUI

/// Find in the conversation: a field, which match of how many, and stepping between them.
/// Return goes to the next match, Shift-Return to the previous, Escape closes.
struct FindBar: View {
    @Binding var query: String
    let count: Int
    let current: Int
    /// More of the transcript can be read to search further back.
    let canSearchEarlier: Bool
    let searchingEarlier: Bool
    var onStep: (Int) -> Void
    var onSearchEarlier: () -> Void
    var onClose: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find", text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { onStep(1) }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    onStep(-1)
                    return .handled
                }
                .onKeyPress(.escape) { onClose(); return .handled }
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #endif
            if !query.isEmpty {
                Text(count == 0 ? "None" : "\(current + 1) of \(count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if searchingEarlier {
                Loading(size: .small)
            } else if canSearchEarlier, !query.isEmpty {
                Button("Earlier", action: onSearchEarlier)
                    .font(.footnote)
                    .help("Search earlier messages")
            }
            Button { onStep(-1) } label: { Image(systemName: "chevron.up") }
                .disabled(count == 0)
                .help("Previous")
            Button { onStep(1) } label: { Image(systemName: "chevron.down") }
                .disabled(count == 0)
                .help("Next")
            Button(action: onClose) { Image(systemName: "xmark") }
                .help("Close")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .glassEffect(.regular, in: Capsule())
        .frame(maxWidth: 520)
        .padding(.horizontal, Space.l)
        .onAppear { focused = true }
    }
}

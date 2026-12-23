import SwiftUI

struct EventLine: View {
    let text: String
    var body: some View {
        Text(text)
            .font(ChatStyle.font(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .frame(maxWidth: .infinity)
    }
}

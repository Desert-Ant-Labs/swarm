import SwiftUI

/// A scrolling column of rows picked by clicking, for a window's middle column. A List there
/// kept every row at one line's height, cutting off a commit's or file's second line.
struct PickStack<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xxs) { content }
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.s)
        }
    }
}

/// A day or group title between a `PickStack`'s rows.
struct PickStackHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.m)
            .padding(.top, Space.m)
            .padding(.bottom, Space.xxs)
    }
}

import SwiftUI

/// A read-only text file with line numbers and syntax colors; long lines scroll
/// sideways or wrap.
struct CodeView: View {
    let text: String
    let fileName: String
    var wrap = false

    var body: some View {
        let lang = CodeHighlighter.language(forFile: fileName)
        let isDiff = ["diff", "patch"].contains((fileName as NSString).pathExtension.lowercased())
        let colored = CodeHighlighter.attributed(text, language: lang, isDiff: isDiff)
        Group {
            if wrap {
                wrapped(colored)
            } else {
                unwrapped(colored)
            }
        }
        .background(Theme.canvas)
        #if DEBUG
        .defaultScrollAnchor(DebugFlag.fileMiddle.isSet ? .center : nil)
        #endif
    }

    /// One block of numbers beside one block of text: fast for long files, and aligned
    /// because nothing wraps.
    private func unwrapped(_ colored: AttributedString) -> some View {
        let lines = max(text.split(separator: "\n", omittingEmptySubsequences: false).count, 1)
        return ScrollView([.vertical, .horizontal]) {
            HStack(alignment: .top, spacing: Space.m) {
                Text((1...lines).map(String.init).joined(separator: "\n"))
                    .mono(13)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.trailing)
                    .accessibilityHidden(true)
                Text(colored)
                    .mono(13)
                    .textSelection(.enabled).selectableTextTint()
                    .fixedSize(horizontal: true, vertical: false)
            }
            .lineSpacing(2)
            .padding(.horizontal, Space.gutter)
            .padding(.vertical, Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A row per line, so a wrapped line stays beside its number. Colors come from the
    /// whole file, so multi-line comments stay colored.
    private func wrapped(_ colored: AttributedString) -> some View {
        let lines = Self.split(colored, text)
        let gutter = CGFloat(String(lines.count).count) * 8 + 4
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(lines.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text("\(i + 1)")
                            .foregroundStyle(.tertiary)
                            .frame(width: gutter, alignment: .trailing)
                            .accessibilityHidden(true)
                        Text(lines[i])
                            .textSelection(.enabled).selectableTextTint()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .mono(13)
                }
            }
            .padding(.horizontal, Space.gutter)
            .padding(.vertical, Space.l)
        }
    }

    private static func split(_ colored: AttributedString, _ text: String) -> [AttributedString] {
        var out: [AttributedString] = []
        var start = text.startIndex
        while true {
            let end = text[start...].firstIndex(of: "\n") ?? text.endIndex
            if let lo = AttributedString.Index(start, within: colored),
               let hi = AttributedString.Index(end, within: colored) {
                out.append(AttributedString(colored[lo..<hi]))
            } else {
                out.append(AttributedString(text[start..<end]))
            }
            guard end < text.endIndex else { break }
            start = text.index(after: end)
        }
        return out
    }
}

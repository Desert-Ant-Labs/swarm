import SwiftUI

/// A read-only text file with line numbers and syntax colors; long lines scroll
/// sideways or wrap.
struct CodeView: View {
    #if os(macOS)
    static let fontSize: CGFloat = 12
    #else
    static let fontSize: CGFloat = 13
    #endif
    /// Room between lines, in points.
    static let lineSpacing: CGFloat = 4
    let text: String
    let fileName: String
    var wrap = false
    var fontSize = CodeView.fontSize
    private var lineSpacing: CGFloat { (fontSize / 3).rounded() }
    /// Room for the line numbers, a digit's width each.
    private func gutter(_ count: Int) -> CGFloat { CGFloat(String(count).count) * fontSize * 0.65 + 4 }
    /// Opens the editor at a line (from 1), offered on each line's context menu.
    var onEditLine: ((Int) -> Void)? = nil
    /// Lines a chat changed (from 1), in the green they have in a diff.
    var changed: [ClosedRange<Int>] = []
    /// Told as a changed line comes into view and leaves it.
    var onChangedInView: (Int, Bool) -> Void = { _, _ in }
    /// The line to bring into view.
    var goTo: Int?
    @State private var width: CGFloat = 0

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
        .background(Theme.document)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        #if DEBUG
        .defaultScrollAnchor(DebugFlag.fileMiddle.isSet ? .center : nil)
        #endif
    }

    /// One block of numbers beside one block of text, aligned because nothing wraps, so a
    /// selection can span lines. A big file goes a line per row instead: drawn as one text, a
    /// 580-line HTML file outgrew what the GPU draws in one piece and showed as empty bars.
    @ViewBuilder private func unwrapped(_ colored: AttributedString) -> some View {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        // A line per row too where lines can be edited, so each has its own menu.
        if onEditLine != nil || all.count > 200 || all.contains(where: { $0.count > 400 }) {
            rows(colored, count: all.count)
        } else {
            block(colored, lines: max(all.count, 1))
        }
    }

    private func rows(_ colored: AttributedString, count: Int) -> some View {
        let lines = Self.split(colored, text)
        let gutter = gutter(lines.count)
        return ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: lineSpacing) {
                ForEach(lines.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text("\(i + 1)")
                            .foregroundStyle(.tertiary)
                            .frame(width: gutter, alignment: .trailing)
                            .accessibilityHidden(true)
                        Text(lines[i])
                            .textSelection(.enabled).selectableTextTint()
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .mono(fontSize)
                    .padding(.horizontal, Space.gutter)
                    .frame(minWidth: width, alignment: .leading)
                    .background { tint(i + 1) }
                    .contentShape(Rectangle())
                    .textMenu(editItems(i + 1))
                }
            }
            .padding(.vertical, Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .keyScrolling()
        .bringsIntoView(goTo)
    }

    private func block(_ colored: AttributedString, lines: Int) -> some View {
        ScrollView([.vertical, .horizontal]) {
            HStack(alignment: .top, spacing: Space.m) {
                Text((1...lines).map(String.init).joined(separator: "\n"))
                    .mono(fontSize)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.trailing)
                    .accessibilityHidden(true)
                Text(colored)
                    .mono(fontSize)
                    .textSelection(.enabled).selectableTextTint()
                    .fixedSize(horizontal: true, vertical: false)
            }
            .lineSpacing(lineSpacing)
            .padding(.horizontal, Space.gutter)
            .padding(.vertical, Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .keyScrolling()
    }

    /// A row per line, so a wrapped line stays beside its number. Colors come from the
    /// whole file, so multi-line comments stay colored.
    private func wrapped(_ colored: AttributedString) -> some View {
        let lines = Self.split(colored, text)
        let gutter = gutter(lines.count)
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: lineSpacing) {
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
                    .mono(fontSize)
                    .padding(.horizontal, Space.gutter)
                    .background { tint(i + 1) }
                    .contentShape(Rectangle())
                    .textMenu(editItems(i + 1))
                }
            }
            .padding(.vertical, Space.l)
        }
        .keyScrolling()
        .bringsIntoView(goTo)
    }

    /// A changed line's green, across the pane and over half the room to its neighbors, so lines
    /// changed together read as one block.
    @ViewBuilder private func tint(_ line: Int) -> some View {
        if changed.contains(where: { $0.contains(line) }) {
            Theme.Diff.addedLine
                .padding(.vertical, -lineSpacing / 2)
                .onScrollVisibilityChange(threshold: 0.05) { onChangedInView(line, $0) }
                .onDisappear { onChangedInView(line, false) }
        }
    }

    private func editItems(_ line: Int) -> [TextMenuItem] {
        guard let onEditLine else { return [] }
        return [TextMenuItem(title: "Edit", symbol: "pencil") { onEditLine(line) }]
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

private extension View {
    /// Scrolls to a line's row, a little under the top so what's before it shows too.
    func bringsIntoView(_ line: Int?) -> some View {
        ScrollViewReader { proxy in
            task(id: line) {
                guard let line else { return }
                withAnimation(Motion.gentle) { proxy.scrollTo(line - 1, anchor: UnitPoint(x: 0, y: 0.25)) }
            }
        }
    }
}

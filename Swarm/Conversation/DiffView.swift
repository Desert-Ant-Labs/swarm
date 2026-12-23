import SwiftUI

/// A change as a review shows it: removed and added lines tinted, a few unchanged lines
/// around each change, long unchanged stretches folded away.
struct DiffView: View {
    let changes: [ToolCall.Change]
    /// The file name, to highlight by its language.
    var fileName: String = ""
    /// How many lines show before the rest is summed up: a step in the chat shows a glance.
    var maxLines = 80
    /// The column's width, so short lines still tint across it while long ones scroll.
    @State private var width: CGFloat = 0

    struct Line: Identifiable {
        enum Kind { case same, added, removed, fold }
        let id: Int
        let kind: Kind
        let text: String
    }

    /// Lines added and removed across all the changes.
    static func counts(_ changes: [ToolCall.Change]) -> (added: Int, removed: Int) {
        changes.reduce((0, 0)) { total, c in
            let lines = diff(c)
            return (total.0 + lines.filter { $0.kind == .added }.count,
                    total.1 + lines.filter { $0.kind == .removed }.count)
        }
    }

    /// The line-by-line difference, with `context` unchanged lines kept around each change.
    static func diff(_ change: ToolCall.Change, context: Int = 3) -> [Line] {
        let old = change.old.isEmpty ? [] : change.old.components(separatedBy: "\n")
        let new = change.new.isEmpty ? [] : change.new.components(separatedBy: "\n")
        let d = new.difference(from: old)
        var removed = Set<Int>(), inserted = Set<Int>()
        for c in d {
            switch c {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        var raw: [(Line.Kind, String)] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, removed.contains(i) { raw.append((.removed, old[i])); i += 1; continue }
            if j < new.count, inserted.contains(j) { raw.append((.added, new[j])); j += 1; continue }
            if i < old.count, j < new.count { raw.append((.same, new[j])); i += 1; j += 1; continue }
            if i < old.count { raw.append((.removed, old[i])); i += 1 } else { raw.append((.added, new[j])); j += 1 }
        }
        let changed = raw.indices.filter { raw[$0].0 != .same }
        var keep = Set<Int>()
        for c in changed { for k in max(0, c - context)...min(raw.count - 1, c + context) { keep.insert(k) } }
        var out: [Line] = []
        var folded = 0
        for (k, line) in raw.enumerated() {
            if line.0 != .same || keep.contains(k) {
                if folded > 0 { out.append(Line(id: out.count, kind: .fold, text: "\(folded) unchanged lines")); folded = 0 }
                out.append(Line(id: out.count, kind: line.0, text: line.1))
            } else {
                folded += 1
            }
        }
        if folded > 0, !out.isEmpty { out.append(Line(id: out.count, kind: .fold, text: "\(folded) unchanged lines")) }
        return out
    }

    var body: some View {
        let lang = CodeHighlighter.language(forFile: fileName)
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                let lines = Self.diff(change)
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(width: width, height: 0)
                        ForEach(lines.prefix(maxLines)) { line in
                            row(line, lang)
                        }
                        if lines.count > maxLines {
                            Text("\(lines.count - maxLines) more lines")
                                .mono(ChatStyle.codeSize(11)).foregroundStyle(.tertiary)
                                .padding(.horizontal, Space.s).padding(.vertical, Space.xs)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
                .clipShape(RoundedRectangle.rounded(Radius.s))
            }
        }
    }

    @ViewBuilder private func row(_ line: Line, _ lang: CodeHighlighter.Language?) -> some View {
        switch line.kind {
        case .fold:
            Text("⋯ " + line.text)
                .mono(ChatStyle.codeSize(11))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.xxs)
        default:
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                    .foregroundStyle(line.kind == .added ? Theme.Diff.added
                                     : line.kind == .removed ? Theme.Diff.removed : .clear)
                    .frame(width: 10)
                Text(CodeHighlighter.attributed(line.text.isEmpty ? " " : line.text, language: lang))
            }
            .mono(ChatStyle.codeSize(11.5))
            .padding(.horizontal, Space.s)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(line.kind == .added ? Theme.Diff.addedLine : line.kind == .removed ? Theme.Diff.removedLine : .clear)
        }
    }
}

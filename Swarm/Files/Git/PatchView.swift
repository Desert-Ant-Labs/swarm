import SwiftUI

/// How a diff is laid out: one column or old beside new, long lines wrapped or scrolled.
struct PatchLayout: Equatable {
    var split = false
    var wrap = false
    var fontSize: CGFloat = 12
}

/// One file's diff as a review reads it: hunks under a quiet header naming where they
/// are, both line numbers in the gutter, removed and added lines tinted, and the words
/// that changed within a line tinted deeper. Syntax colored by the file's language.
struct PatchView: View {
    let file: GitPatch.File
    var layout = PatchLayout()
    /// Past this many lines the rest waits behind a button, so a huge file opens at once.
    var initialLines = 2500
    @State private var showAll = false
    @State private var viewport: CGFloat = 0

    var body: some View {
        let lang = CodeHighlighter.language(forFile: file.name)
        let digits = String(maxLineNumber).count
        Group {
            if layout.split {
                content(lang: lang, digits: digits, wrap: true)
            } else if layout.wrap {
                content(lang: lang, digits: digits, wrap: true)
            } else {
                ScrollView(.horizontal) {
                    content(lang: lang, digits: digits, wrap: false)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: viewport, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewport = $0 }
        .background(Theme.surface.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: Radius.s + 2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.s + 2, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
        }
    }

    private var maxLineNumber: Int {
        file.hunks.last.map { h in h.lines.compactMap { max($0.old ?? 0, $0.new ?? 0) }.max() ?? h.newStart } ?? 1
    }

    /// The hunks to draw, each cut to what's left of the line budget.
    private var shownHunks: [ShownHunk] {
        var budget = showAll ? Int.max : initialLines
        var out: [ShownHunk] = []
        for hunk in file.hunks where budget > 0 {
            let lines = Array(hunk.lines.prefix(budget))
            budget -= lines.count
            out.append(ShownHunk(hunk: hunk, lines: lines))
        }
        return out
    }

    private struct ShownHunk: Identifiable {
        var id: Int { hunk.id }
        let hunk: GitPatch.Hunk
        let lines: [GitPatch.Line]
    }

    @ViewBuilder private func content(lang: CodeHighlighter.Language?, digits: Int, wrap: Bool) -> some View {
        let total = file.lineCount
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shownHunks) { shown in
                HunkHeader(hunk: shown.hunk, digits: digits, split: layout.split, size: layout.fontSize)
                if layout.split {
                    ForEach(SplitRow.rows(shown.lines)) { row in
                        SplitLine(row: row, lang: lang, digits: digits, size: layout.fontSize)
                    }
                } else {
                    ForEach(shown.lines) { line in
                        UnifiedLine(line: line, lang: lang, digits: digits, wrap: wrap, size: layout.fontSize)
                    }
                }
            }
            if !showAll, total > initialLines {
                Button("Show \(total - initialLines) More Lines") { showAll = true }
                    .buttonStyle(.borderless)
                    .font(.footnote)
                    .padding(Space.m)
            }
        }
    }
}

// MARK: - Rows

private enum DiffColors {
    static let added = DiffView.addedTint
    static let removed = DiffView.removedTint
    static let addedWord = Theme.adaptive(light: 0xBFDDC6, dark: 0x2F5A3B)
    static let removedWord = Theme.adaptive(light: 0xEDC3B2, dark: 0x6B3529)
    static let addedGutter = Theme.adaptive(light: 0xD6E8DA, dark: 0x1A2C20)
    static let removedGutter = Theme.adaptive(light: 0xF0D8CE, dark: 0x33201C)

    static func line(_ kind: GitPatch.Line.Kind) -> Color {
        switch kind { case .added: added; case .removed: removed; case .context: .clear }
    }
    static func gutter(_ kind: GitPatch.Line.Kind) -> Color {
        switch kind { case .added: addedGutter; case .removed: removedGutter; case .context: .clear }
    }
}

/// The code of one line: syntax colors, with the changed words behind a deeper tint.
private func lineText(_ line: GitPatch.Line, _ lang: CodeHighlighter.Language?) -> AttributedString {
    var out = CodeHighlighter.attributed(line.text.isEmpty ? " " : line.text, language: lang)
    guard !line.changed.isEmpty, !line.text.isEmpty else { return out }
    let tint = line.kind == .added ? DiffColors.addedWord : DiffColors.removedWord
    let count = out.characters.count
    for r in line.changed where r.lowerBound < count {
        let lo = out.characters.index(out.startIndex, offsetBy: r.lowerBound)
        let hi = out.characters.index(out.startIndex, offsetBy: min(r.upperBound, count))
        out[lo..<hi].backgroundColor = tint
    }
    return out
}

private struct Gutter: View {
    let number: Int?
    let digits: Int
    let size: CGFloat

    var body: some View {
        Text(number.map(String.init) ?? "")
            .font(Theme.mono(size - 1))
            .monospacedDigit()
            .foregroundStyle(.tertiary)
            .frame(width: CGFloat(max(digits, 2)) * size * 0.62 + Space.s, alignment: .trailing)
    }
}

private struct UnifiedLine: View {
    let line: GitPatch.Line
    let lang: CodeHighlighter.Language?
    let digits: Int
    let wrap: Bool
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Gutter(number: line.old, digits: digits, size: size)
                Gutter(number: line.new, digits: digits, size: size)
            }
            .padding(.trailing, Space.s)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(DiffColors.gutter(line.kind))
            Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                .font(Theme.mono(size))
                .foregroundStyle(line.kind == .added ? CodeHighlighter.string : CodeHighlighter.number)
                .frame(width: size * 1.1)
            Text(lineText(line, lang))
                .font(Theme.mono(size))
                .lineLimit(wrap ? nil : 1)
                .fixedSize(horizontal: !wrap, vertical: true)
                .textSelection(.enabled)
                .padding(.trailing, Space.m)
            if line.noNewline {
                Image(systemName: "return").font(.system(size: size * 0.8)).foregroundStyle(.tertiary)
                    .help("No newline at end of file")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DiffColors.line(line.kind))
    }
}

/// A hunk's place: the function or section git names, or its first line.
private struct HunkHeader: View {
    let hunk: GitPatch.Hunk
    let digits: Int
    let split: Bool
    let size: CGFloat

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "ellipsis")
                .font(.system(size: size * 0.85, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: CGFloat(max(digits, 2)) * size * 0.62 * (split ? 1 : 2) + Space.s * (split ? 1 : 2), alignment: .trailing)
            Text(hunk.section.isEmpty ? "Line \(hunk.newStart)" : hunk.section.trimmingCharacters(in: .whitespaces))
                .font(Theme.mono(size - 0.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035))
    }
}

/// A row of the side-by-side view: the old line on the left, the new on the right.
struct SplitRow: Identifiable {
    let id: Int
    let left: GitPatch.Line?
    let right: GitPatch.Line?

    /// Unchanged lines on both sides; each run of removed lines beside the added lines after it.
    static func rows(_ lines: [GitPatch.Line]) -> [SplitRow] {
        var rows: [SplitRow] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if line.kind == .context {
                rows.append(SplitRow(id: line.id, left: line, right: line))
                i += 1
                continue
            }
            var removed: [GitPatch.Line] = [], added: [GitPatch.Line] = []
            while i < lines.count, lines[i].kind == .removed { removed.append(lines[i]); i += 1 }
            while i < lines.count, lines[i].kind == .added { added.append(lines[i]); i += 1 }
            for k in 0..<max(removed.count, added.count) {
                let l = k < removed.count ? removed[k] : nil, r = k < added.count ? added[k] : nil
                rows.append(SplitRow(id: (l ?? r)!.id, left: l, right: r))
            }
        }
        return rows
    }
}

private struct SplitLine: View {
    let row: SplitRow
    let lang: CodeHighlighter.Language?
    let digits: Int
    let size: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            half(row.left, number: row.left?.old)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.5)
            half(row.right, number: row.right?.new)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func half(_ line: GitPatch.Line?, number: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Gutter(number: number, digits: digits, size: size)
                .padding(.trailing, Space.s)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(line.map { DiffColors.gutter($0.kind) } ?? .clear)
            if let line {
                Text(lineText(line, lang))
                    .font(Theme.mono(size))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.trailing, Space.s)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(line.map { DiffColors.line($0.kind) } ?? Color.primary.opacity(0.02))
    }
}

/// A file's diff under its name, folding open and closed, as a commit lists them.
struct PatchFileSection: View {
    let file: GitPatch.File
    let layout: PatchLayout
    @State private var open: Bool

    init(file: GitPatch.File, layout: PatchLayout) {
        self.file = file
        self.layout = layout
        _open = State(initialValue: file.lineCount < 800)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button { withAnimation(Motion.quick) { open.toggle() } } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(file.name).font(Theme.mono(13, weight: .semibold))
                        .strikethrough(file.isDeleted)
                    if !file.folder.isEmpty {
                        PathText(file.folder).font(.caption).foregroundStyle(.secondary)
                    }
                    if let old = file.oldPath {
                        Text("from \((old as NSString).lastPathComponent)").font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: Space.s)
                    PatchStats(file: file)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                if file.isBinary {
                    Text("Binary file").font(.footnote).foregroundStyle(.secondary).padding(.leading, Space.l)
                } else if file.hunks.isEmpty {
                    Text(file.oldPath != nil ? "Moved, no changes" : "No text changes").font(.footnote).foregroundStyle(.secondary)
                        .padding(.leading, Space.l)
                } else {
                    PatchView(file: file, layout: layout)
                }
            }
        }
    }
}

/// Lines added and removed, and a five-block bar of the balance, as GitHub shows it.
struct PatchStats: View {
    let added: Int
    let removed: Int
    var tag: String?

    init(file: GitPatch.File) {
        added = file.added
        removed = file.removed
        tag = file.isNew ? "New" : file.isDeleted ? "Removed" : nil
    }

    init(added: Int, removed: Int) {
        self.added = added
        self.removed = removed
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            if let tag { Text(tag).foregroundStyle(.secondary) }
            if added > 0 { Text("+\(added)").foregroundStyle(CodeHighlighter.string) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(CodeHighlighter.number) }
            if added + removed > 0 {
                HStack(spacing: 1.5) {
                    let green = Int((Double(added) / Double(added + removed) * 5).rounded())
                    ForEach(0..<5, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(i < green ? CodeHighlighter.string : CodeHighlighter.number)
                            .frame(width: 6, height: 6)
                    }
                }
            }
        }
        .font(.caption.monospacedDigit())
    }
}

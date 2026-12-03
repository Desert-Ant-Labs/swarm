import Foundation
import MarkdownUI

/// A Markdown table as plain cells, for copying as aligned text or as rows a spreadsheet pastes into cells.
struct CopiedTable: Equatable {
    enum Alignment: Equatable { case leading, center, trailing }

    /// The header row first, each cell's text without its Markdown.
    let rows: [[String]]
    /// The same cells with their Markdown, for drawing them.
    let sources: [[String]]
    let alignments: [Alignment]

    /// Parses the Markdown MarkdownUI gives a table block: a header, the delimiter row, then the body.
    init?(markdown: String) {
        let lines = markdown.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }
        let delimiters = Self.cells(lines[1])
        guard !delimiters.isEmpty, delimiters.allSatisfy({ $0.contains("-") && $0.allSatisfy { "-: ".contains($0) } })
        else { return nil }
        let width = delimiters.count
        sources = ([lines[0]] + lines.dropFirst(2)).map { line in
            Array((Self.cells(line) + Array(repeating: "", count: width)).prefix(width))
        }
        let raw = sources.map { $0.map(Self.plain) }
        rows = raw
        alignments = delimiters.enumerated().map { column, delimiter in
            let left = delimiter.hasPrefix(":"), right = delimiter.hasSuffix(":")
            if left && right { return .center }
            if right { return .trailing }
            if left { return .leading }
            // Unmarked: numbers line up on the right, as in a spreadsheet.
            let body = raw.dropFirst().map { $0[column] }.filter { !$0.isEmpty }
            return !body.isEmpty && body.allSatisfy(Self.isNumber) ? .trailing : .leading
        }
    }

    // MARK: Output

    /// A Markdown table padded so its columns line up in a monospaced font, as it reads in a code
    /// block or a terminal, and still a valid table where Markdown renders.
    var text: String {
        let widths = alignments.indices.map { column in
            max(3, rows.map { Self.escaped($0[column]).count }.max() ?? 0)
        }
        func line(_ cells: [String]) -> String {
            "| " + cells.enumerated().map { column, cell in pad(Self.escaped(cell), to: widths[column], alignments[column]) }
                .joined(separator: " | ") + " |"
        }
        let rule = "| " + alignments.enumerated().map { column, alignment in
            let dashes = widths[column]
            return switch alignment {
            case .leading: String(repeating: "-", count: dashes)
            case .center: ":" + String(repeating: "-", count: dashes - 2) + ":"
            case .trailing: String(repeating: "-", count: dashes - 1) + ":"
            }
        }.joined(separator: " | ") + " |"
        return ([line(rows[0]), rule] + rows.dropFirst().map(line)).joined(separator: "\n")
    }

    /// Tab-separated rows: a spreadsheet pastes them into cells.
    var tabSeparated: String {
        rows.map { $0.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t") }
            .joined(separator: "\n")
    }

    /// A pipe in a cell, escaped so the copied text stays a table where Markdown renders.
    private static func escaped(_ cell: String) -> String { cell.replacingOccurrences(of: "|", with: "\\|") }

    // MARK: Parsing

    /// A row's cells, split on pipes that aren't escaped or inside code.
    private static func cells(_ line: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var inCode = false
        var escaped = false
        for c in line {
            if escaped { cell.append(c); escaped = false; continue }
            switch c {
            case "\\": cell.append(c); escaped = true
            case "`": cell.append(c); inCode.toggle()
            case "|" where !inCode: cells.append(cell); cell = ""
            default: cell.append(c)
            }
        }
        cells.append(cell)
        if line.hasPrefix("|") { cells.removeFirst() }
        if line.hasSuffix("|"), !line.hasSuffix("\\|"), !cells.isEmpty { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// A cell's text without its Markdown: `**12.3**` copies as 12.3.
    private static func plain(_ cell: String) -> String {
        let unescaped = cell.replacingOccurrences(of: "\\|", with: "|")
        guard unescaped.contains(where: { "*_`[<~\\".contains($0) }) else { return unescaped }
        return MarkdownContent(unescaped).renderPlainText()
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// A measurement: 12.3, -4%, 1,024, 3.2x, 140 ms, ~2 s, $5.
    static func isNumber(_ cell: String) -> Bool {
        cell.range(of: #"^[~≈<>±+\-−]?\s*\$?\d[\d.,]*\s*(%|x|×|[a-zA-Zµ/]{1,6})?$"#, options: .regularExpression) != nil
            || ["-", "—", "–", "n/a", "N/A"].contains(cell)
    }

    private func pad(_ s: String, to width: Int, _ alignment: Alignment) -> String {
        let room = max(width - s.count, 0)
        return switch alignment {
        case .leading: s + String(repeating: " ", count: room)
        case .trailing: String(repeating: " ", count: room) + s
        case .center:
            String(repeating: " ", count: room / 2) + s + String(repeating: " ", count: room - room / 2)
        }
    }
}

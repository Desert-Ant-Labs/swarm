import SwiftUI

/// The YAML block some Markdown files open with (Obsidian's properties), between two `---`
/// lines. Markdown would read it as a rule and a heading, so it's taken off and shown on its own.
enum FrontMatter {
    struct Property: Hashable {
        let key: String
        let value: String
    }

    /// The properties and the rest of the file; no properties when it doesn't open with a block.
    static func split(_ text: String) -> ([Property], String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }),
              end <= 60 else { return ([], text) }
        var props: [Property] = []
        for line in lines[1..<end] {
            let s = String(line)
            if s.hasPrefix(" ") || s.hasPrefix("\t") || s.hasPrefix("-"), let last = props.popLast() {
                // A list item or continuation under the last key.
                let item = s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "- "))
                props.append(Property(key: last.key, value: last.value.isEmpty ? item : last.value + ", " + item))
                continue
            }
            guard let colon = s.firstIndex(of: ":") else { continue }
            let key = String(s[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(s[s.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("[") && value.hasSuffix("]") { value = String(value.dropFirst().dropLast()) }
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !key.isEmpty else { continue }
            props.append(Property(key: key, value: value))
        }
        return (props, lines[(end + 1)...].joined(separator: "\n"))
    }
}

/// The properties above a note: keys quiet on the left, values beside them.
struct FrontMatterView: View {
    let properties: [FrontMatter.Property]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.l, verticalSpacing: Space.xs) {
            ForEach(properties, id: \.self) { p in
                GridRow {
                    Text(p.key)
                        .foregroundStyle(.tertiary)
                    Text(p.value)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
        .padding(.bottom, Space.s)
    }
}

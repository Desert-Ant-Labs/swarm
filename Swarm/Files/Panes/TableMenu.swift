import SwiftUI
import MarkdownUI
import ImageIO
import UniformTypeIdentifiers

extension View {
    /// Right-click or long-press a Markdown table to copy it as aligned text or as a picture.
    func tableMenu(_ content: MarkdownContent) -> some View {
        modifier(TableMenu(content: content))
    }
}

private struct TableMenu: ViewModifier {
    let content: MarkdownContent
    @Environment(\.colorScheme) private var colorScheme

    func body(content view: Content) -> some View {
        view.contextMenu {
            if let table = CopiedTable(markdown: content.renderMarkdown()) {
                Button("Copy Table", systemImage: "tablecells") { Pasteboard.setTable(table) }
                Button("Copy Table as Image", systemImage: "photo") {
                    if let png = TableImage.png(table, colorScheme: colorScheme) {
                        Pasteboard.setImage(png, ext: "png")
                    }
                }
            }
        }
    }
}

/// A table drawn on its own in the app's table style, on the canvas with room around it. A grid,
/// not MarkdownUI's table, whose lines between rows need a second layout pass a renderer doesn't make.
struct TableImage: View {
    let table: CopiedTable
    private static let textSize: CGFloat = 15

    var body: some View {
        let last = table.sources.count - 1
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(table.sources.indices, id: \.self) { row in
                GridRow {
                    ForEach(table.alignments.indices, id: \.self) { column in
                        cell(table.sources[row][column], header: row == 0, alignment: table.alignments[column])
                    }
                }
                if row < last {
                    Theme.hairline.frame(height: 1).gridCellUnsizedAxes(.horizontal)
                }
            }
        }
        .fixedSize()
        .padding(Space.xl)
        .background(Theme.canvas)
    }

    private func cell(_ source: String, header: Bool, alignment: CopiedTable.Alignment) -> some View {
        Markdown(source)
            .markdownTheme(.tableImage)
            .markdownTextStyle {
                FontSize(Self.textSize)
                if header { FontWeight(.semibold); FontSize(Self.textSize * 0.9) }
            }
            .fixedSize()
            .padding(.vertical, Self.textSize * 0.55)
            .padding(.horizontal, Self.textSize * 0.8)
            .frame(maxWidth: .infinity, alignment: alignment.frame)
            .frame(maxHeight: .infinity)
            .background(header ? Theme.surface : Color.clear)
    }

    /// The table as PNG bytes, at the screen's sharpness, in the appearance it shows in.
    @MainActor static func png(_ table: CopiedTable, colorScheme: ColorScheme) -> Data? {
        let renderer = ImageRenderer(content: TableImage(table: table).environment(\.colorScheme, colorScheme))
        #if os(iOS)
        renderer.scale = 3
        #else
        renderer.scale = 2
        #endif
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

private extension CopiedTable.Alignment {
    var frame: SwiftUI.Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

extension Pasteboard {
    /// A table as aligned text, with tab-separated rows alongside for apps that paste into cells.
    static func setTable(_ table: CopiedTable) {
        #if os(iOS)
        UIPasteboard.general.setItems([[
            UTType.utf8PlainText.identifier: table.text,
            UTType.utf8TabSeparatedText.identifier: table.tabSeparated,
        ]])
        #else
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(table.text, forType: .string)
        pb.setString(table.tabSeparated, forType: NSPasteboard.PasteboardType(UTType.utf8TabSeparatedText.identifier))
        #endif
    }
}

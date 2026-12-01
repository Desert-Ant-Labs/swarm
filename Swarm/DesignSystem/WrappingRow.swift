import SwiftUI

/// Lays views out in a row that wraps onto new lines, never wider than it is offered.
/// With trailing alignment each line hugs the right edge, as your messages do.
struct WrappingRow: Layout {
    var spacing: CGFloat
    var alignment: HorizontalAlignment = .leading

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(subviews, within: proposal.width ?? .infinity)
        let width = frames.map(\.maxX).max() ?? 0
        let height = frames.map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = place(subviews, within: bounds.width)
        let lineEnds = Dictionary(frames.map { ($0.minY, $0.maxX) }, uniquingKeysWith: max)
        for (subview, frame) in zip(subviews, frames) {
            let shift = alignment == .trailing ? bounds.width - (lineEnds[frame.minY] ?? frame.maxX) : 0
            subview.place(at: CGPoint(x: bounds.minX + frame.minX + shift, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, within maxWidth: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let width = min(size.width, maxWidth)
            if x > 0, x + width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: width, height: size.height))
            x += width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

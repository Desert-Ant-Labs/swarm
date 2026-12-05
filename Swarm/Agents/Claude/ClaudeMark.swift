import SwiftUI

/// Claude's starburst mark, drawn in the surrounding text color.
struct ClaudeMark: View {
    var size: CGFloat = 12

    var body: some View {
        Starburst()
            .fill(.foreground)
            .frame(width: size, height: size)
            .accessibilityLabel("Claude")
    }
}

extension ClaudeMark {
    /// The mark as an image for toolbar buttons, so the whole button takes taps
    /// (a shape label only takes taps on its rays).
    nonisolated static func image(size: CGFloat) -> Image {
        Image(size: CGSize(width: size, height: size)) { context in
            context.fill(Starburst().path(in: CGRect(x: 0, y: 0, width: size, height: size)), with: .foreground)
        }
    }
}

private struct Starburst: Shape {
    /// Ray lengths as a fraction of the radius, going round.
    private let lengths: [CGFloat] = [1.0, 0.82, 0.94, 0.78, 0.98, 0.86, 0.92, 0.8, 1.0, 0.84, 0.9, 0.79]

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let width = r * 0.17
        var p = Path()
        for (i, l) in lengths.enumerated() {
            let a = CGFloat(i) / CGFloat(lengths.count) * 2 * .pi - .pi / 2
            let inner = CGPoint(x: c.x + cos(a) * r * 0.08, y: c.y + sin(a) * r * 0.08)
            let outer = CGPoint(x: c.x + cos(a) * r * l, y: c.y + sin(a) * r * l)
            var ray = Path()
            ray.move(to: inner)
            ray.addLine(to: outer)
            p.addPath(ray.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round)))
        }
        return p
    }
}

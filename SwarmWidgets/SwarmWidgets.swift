import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SwarmWidgets: WidgetBundle {
    var body: some Widget {
        SwarmLiveActivity()
    }
}

/// The Lock Screen card and Dynamic Island: the sessions with news, the most pressing first.
struct SwarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SwarmActivity.self) { context in
            LockScreenView(state: context.state)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Mark().frame(width: 22, height: 22).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Counts(state: s).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Rows(rows: Array(s.rows.prefix(2)))
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                Mark().frame(width: 16, height: 16)
            } compactTrailing: {
                Counts(state: s)
            } minimal: {
                let n = s.waiting > 0 ? s.waiting : (s.working > 0 ? s.working : s.fresh)
                Text("\(n)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(s.waiting > 0 ? Attention.color : .white)
            }
        }
    }
}

private struct LockScreenView: View {
    let state: SwarmActivity.ContentState
    private static let rows = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Mark().frame(width: 20, height: 20)
                Text("Swarm").font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Counts(state: state)
            }
            // Two rows: iOS cuts the Lock Screen card off past about 160 points.
            Rows(rows: Array(state.rows.prefix(Self.rows)))
            HStack {
                if state.news > Self.rows {
                    Text("\(state.news - Self.rows) more with news")
                }
                Spacer(minLength: 0)
                Text("Updated \(state.updated, style: .time)")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }
}

/// A session per row: its state and name, then its latest news on a line of its own, where it
/// has the width to say something.
private struct Rows: View {
    let rows: [SwarmActivity.Row]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    StateMark(kind: row.kind)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let detail = row.detail {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

/// A filled attention dot when waiting, a ring when working, a quiet dot when new.
private struct StateMark: View {
    let kind: SwarmActivity.Row.Kind
    var body: some View {
        Group {
            switch kind {
            case .waiting: Circle().fill(Attention.color).frame(width: 7, height: 7)
            case .working: Circle().strokeBorder(.secondary, lineWidth: 1.5).frame(width: 8, height: 8)
            case .fresh: Circle().fill(.secondary).frame(width: 6, height: 6)
            }
        }
        .frame(width: 10)
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }
}

/// Counts of waiting, working and new sessions.
private struct Counts: View {
    let state: SwarmActivity.ContentState
    var body: some View {
        HStack(spacing: 8) {
            if state.waiting > 0 {
                Label("\(state.waiting)", systemImage: "hand.raised.fill")
                    .foregroundStyle(Attention.color)
            }
            if state.working > 0 {
                Label("\(state.working)", systemImage: "circle.dotted")
                    .foregroundStyle(.secondary)
            }
            if state.fresh > 0 {
                Label("\(state.fresh)", systemImage: "circle.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption.weight(.semibold))
        .labelStyle(.titleAndIcon)
    }
}

private enum Attention {
    static let color = Color(uiColor: UIColor { traits in
        rgb(traits.userInterfaceStyle == .dark ? SharedColors.attentionDark : SharedColors.attentionLight)
    })

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The Desert Ant mark, drawn in code so the widget needs no image asset.
private struct Mark: View {
    @Environment(\.colorScheme) private var scheme
    private static let cells: [CGRect] = [
        CGRect(x: 17.9, y: 7.5, width: 4.2, height: 23),
        CGRect(x: 9.5, y: 12.43, width: 4.2, height: 4.42),
        CGRect(x: 26.3, y: 12.43, width: 4.2, height: 4.42),
        CGRect(x: 13.7, y: 16.72, width: 4.2, height: 4.43),
        CGRect(x: 22.1, y: 16.72, width: 4.2, height: 4.43),
        CGRect(x: 9.5, y: 21.15, width: 4.2, height: 4.42),
        CGRect(x: 26.3, y: 21.15, width: 4.2, height: 4.42),
    ]
    var body: some View {
        Canvas { gc, size in
            let r = RoundedRectangle(cornerRadius: size.width * 0.22, style: .continuous)
            let plate: Color = scheme == .dark ? .white : .black
            let glyph: Color = scheme == .dark ? .black : .white
            gc.fill(r.path(in: CGRect(origin: .zero, size: size)), with: .color(plate))
            let sx = size.width / 40, sy = size.height / 38
            for c in Self.cells {
                gc.fill(Path(CGRect(x: c.minX * sx, y: c.minY * sy, width: c.width * sx, height: c.height * sy)),
                        with: .color(glyph))
            }
        }
    }
}

import SwiftUI

/// The colors a session can be tagged with: slightly muted hues, shades from green to blue, and three grays.
/// Stored by slot name, so existing tags survive a palette change.
enum SessionTag: String, CaseIterable, Identifiable {
    case red, orange, yellow, sage, green, forest, seafoam, sky, blue, navy, purple, silver, gray, graphite
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .red: Theme.color(Theme.palette.tags.red)
        case .orange: Theme.color(Theme.palette.tags.orange)
        case .yellow: Theme.color(Theme.palette.tags.yellow)
        case .sage: Theme.color(Theme.palette.tags.sage)
        case .green: Theme.color(Theme.palette.tags.green)
        case .forest: Theme.color(Theme.palette.tags.forest)
        case .seafoam: Theme.color(Theme.palette.tags.seafoam)
        case .sky: Theme.color(Theme.palette.tags.sky)
        case .blue: Theme.color(Theme.palette.tags.blue)
        case .navy: Theme.color(Theme.palette.tags.navy)
        case .purple: Theme.color(Theme.palette.tags.purple)
        case .silver: Theme.color(Theme.palette.tags.silver)
        case .gray: Theme.color(Theme.palette.tags.gray)
        case .graphite: Theme.color(Theme.palette.tags.graphite)
        }
    }
}

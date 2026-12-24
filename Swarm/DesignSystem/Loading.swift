import SwiftUI

/// Swarm's loading indicator: the Desert Ant mark with the brand's chase lighting one cell at a time.
/// With Reduce Motion, the mark pulses in place instead.
struct Loading: View {
    enum Size { case mini, small, medium, large }
    var size: Size = .medium
    var label: String?
    /// Off, the mark stops lighting cells, for a loader kept in place while it's faded out.
    var running = true

    var body: some View {
        VStack(spacing: Space.m) {
            MovingLayer(drawing: .mark, running: running)
                .frame(width: width, height: width * 23 / 21)
                .accessibilityElement()
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityLabel(label ?? "Loading")
            if let label {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// The glyph's width, kept small so the mark reads as a hint that work is underway.
    private var width: CGFloat {
        switch size {
        case .mini: 9
        case .small: 12
        case .medium: 16
        case .large: 22
        }
    }
}

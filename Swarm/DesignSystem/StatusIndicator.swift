import SwiftUI

/// The small mark next to a session: a thin spinning ring while working, a pulsing dot when it needs you, nothing when idle.
struct StatusIndicator: View {
    let state: AgentState
    var size: CGFloat = 14
    /// False while laid out but hidden, so nothing animates out of sight.
    var running = true

    var body: some View {
        ZStack {
            switch state {
            case .working:
                WorkingRing(size: size, running: running)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            case .needsYou:
                Circle()
                    .fill(Theme.attention)
                    .frame(width: size * 0.6, height: size * 0.6)
                    .phaseAnimator([1.0, 0.55]) { dot, phase in dot.opacity(phase) } animation: { _ in
                        .easeInOut(duration: 1.1)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.4)))
            case .idle, .none:
                EmptyView()
            }
        }
        .frame(width: size, height: size)
        .animation(Motion.quick, value: state)
        .accessibilityLabel(state.label)
    }
}

/// A thin partial arc turning steadily. One repeating rotation the renderer runs on its own,
/// not a timeline that rebuilt the view every frame, hidden or not.
private struct WorkingRing: View {
    let size: CGFloat
    let running: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turned = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 1.6)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .rotationEffect(.degrees(turned ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear(perform: turn)
        .onChange(of: running) { turn() }
        .onChange(of: reduceMotion) { turn() }
    }

    private func turn() {
        if running && !reduceMotion {
            guard !turned else { return }
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { turned = true }
        } else {
            var stop = Transaction()
            stop.disablesAnimations = true
            withTransaction(stop) { turned = false }
        }
    }
}

/// A word next to the indicator, for places with room: "Working", "Needs you".
struct StatusBadge: View {
    let state: AgentState
    var running = true
    var body: some View {
        if state == .needsYou || state == .working {
            HStack(spacing: Space.xs + 2) {
                StatusIndicator(state: state, size: 12, running: running)
                Text(state.label)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(state == .needsYou ? Theme.attention : .secondary)
            .transition(Motion.appear)
        }
    }
}

import SwiftUI

extension View {
    /// A full-width blur under a title bar or pane bar that fades out a band below the bar, shown only once
    /// content scrolls beneath the bar; the scrollbar starts below the blur. Inside a pane, the pane's bar
    /// draws the blur, so the blur also covers the bar, as under the window's toolbar.
    func scrollTopFade() -> some View { modifier(ScrollTopFade()) }
}

extension EnvironmentValues {
    /// A pane bar above draws the fade, so scroll views below only report their scrolling.
    @Entry var paneBarDrawsFade = false
}

/// Whether the scroll view under a pane's bar has content scrolled beneath it.
struct ScrolledUnderBar: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct ScrollTopFade: ViewModifier {
    @Environment(\.paneBarDrawsFade) private var barDraws
    @State private var scrolled = false

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(true, for: .top)
            .contentMargins(.top, TopFade.band, for: .scrollIndicators)
            // The offset, not a Bool: the action runs only on changes, and a view that opens
            // already scrolled (a chat at its end) would never report the first value.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                let now = offset > 2
                if now != scrolled { withAnimation(Motion.quick) { scrolled = now } }
            }
            .preference(key: ScrolledUnderBar.self, value: scrolled)
            .overlay(alignment: .top) {
                if !barDraws { TopFade(reach: .safeArea).opacity(scrolled ? 1 : 0) }
            }
    }
}

extension View {
    /// The fade behind a pane's bar, from the window's top edge to a band below the bar.
    func paneBarBackground(scrolled: Bool) -> some View {
        background(alignment: .top) {
            TopFade(reach: .whole)
                .opacity(scrolled ? 1 : 0)
                .animation(Motion.quick, value: scrolled)
        }
    }
}

/// Strongest at the window edge, still strong behind the bar, and clear a band below it.
struct TopFade: View {
    enum Reach {
        /// Overlaid on content: covers the safe area above it, where the bar is.
        case safeArea
        /// Behind a bar: covers the bar itself and whatever is above it.
        case whole
    }

    static let band: CGFloat = 36
    var reach: Reach = .safeArea

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top + (reach == .whole ? proxy.size.height : 0)
            let height = top + Self.band
            ZStack {
                Rectangle().fill(.regularMaterial)
                Theme.canvas.opacity(0.6)
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black.opacity(0.9), location: top * 0.8 / height),
                                       .init(color: .black.opacity(0.55), location: top / height),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(height: height)
            .offset(y: -proxy.safeAreaInsets.top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

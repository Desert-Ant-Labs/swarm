import SwiftUI

extension View {
    /// Up and Down scroll a line's worth, Space and Page Down a screen. With `stops`, the
    /// tops of a document's headings in `KeyScrolling.space`, Left and Right go to the one
    /// before or after.
    func keyScrolling(stops: [CGFloat]? = nil) -> some View {
        modifier(KeyScrolling(stops: stops))
    }
}

struct KeyScrolling: ViewModifier {
    /// The coordinate space of the scroll view's content, for measuring `stops`.
    nonisolated static let space = "keyScrollingContent"
    var stops: [CGFloat]?
    /// Takes the keys at once in a file's own window; beside a conversation, after a click,
    /// so the composer keeps them.
    @Environment(\.isFileWindow) private var isFileWindow
    @State private var position = ScrollPosition()
    @State private var geometry: ScrollGeometry?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, new in geometry = new }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { if isFileWindow { focused = true } }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .space, .pageUp, .pageDown]) { press in
                guard let geometry else { return .ignored }
                let top = geometry.contentOffset.y
                let page = geometry.visibleRect.height * 0.85
                let line: CGFloat = 60
                var target: CGFloat
                switch press.key {
                case .downArrow: target = top + line
                case .upArrow: target = top - line
                case .pageDown: target = top + page
                case .pageUp: target = top - page
                case .space: target = press.modifiers.contains(.shift) ? top - page : top + page
                case .rightArrow:
                    guard let stops else { return .ignored }
                    guard let next = stops.sorted().first(where: { $0 - Space.m > top + 2 }) else { return .handled }
                    target = next - Space.m
                case .leftArrow:
                    guard let stops else { return .ignored }
                    target = (stops.sorted().last { $0 - Space.m < top - 2 } ?? 0) - Space.m
                default: return .ignored
                }
                let end = max(geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                              - geometry.containerSize.height, 0)
                target = min(max(target, -geometry.contentInsets.top), end - geometry.contentInsets.top)
                withAnimation(Motion.gentle) { position.scrollTo(y: target) }
                return .handled
            }
    }
}

import SwiftUI

extension View {
    /// Up and Down scroll a line's worth, Space and Page Down a screen. With `stops`, the
    /// tops of a document's headings in `KeyScrolling.space`, Left and Right go to the one
    /// before or after.
    func keyScrolling(stops: [CGFloat]? = nil, place: DocumentPlace? = nil) -> some View {
        modifier(KeyScrolling(stops: stops, place: place))
    }
}

/// Where a rendered document is scrolled to, by line, so the editor opens at the place you were
/// reading and the preview comes back to where you were writing.
@MainActor @Observable
final class DocumentPlace {
    /// Where each block starts, by its line, in `KeyScrolling.space`.
    @ObservationIgnored var tops: [Int: CGFloat] = [:]
    @ObservationIgnored fileprivate(set) var offset: CGFloat = 0
    fileprivate(set) var goal: CGFloat?

    /// The line of the block at the top of the visible area.
    var topLine: Int {
        tops.filter { $0.value <= offset + Space.xl }.max { $0.value < $1.value }?.key ?? 1
    }

    /// Scrolls the block that holds `line` to the top.
    func show(line: Int) {
        goal = line <= 1 ? 0 : tops.filter { $0.key <= line }.max { $0.key < $1.key }?.value
    }
}

struct KeyScrolling: ViewModifier {
    /// The coordinate space of the scroll view's content, for measuring `stops`.
    nonisolated static let space = "keyScrollingContent"
    var stops: [CGFloat]?
    var place: DocumentPlace?
    /// Takes the keys at once in a file's own window; beside a conversation, after a click,
    /// so the composer keeps them.
    @Environment(\.isFileWindow) private var isFileWindow
    @State private var position = ScrollPosition()
    @State private var geometry: ScrollGeometry?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, new in
                geometry = new
                place?.offset = new.contentOffset.y + new.contentInsets.top
            }
            .onChange(of: place?.goal) { _, goal in
                guard let goal else { return }
                let top = geometry?.contentInsets.top ?? 0
                position.scrollTo(y: goal <= 0 ? -top : goal - top - Space.l)
                place?.goal = nil
            }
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

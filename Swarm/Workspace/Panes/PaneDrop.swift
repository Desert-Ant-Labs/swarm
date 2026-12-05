import SwiftUI

/// Where a dragged session lands: beside the pane at an edge, or in its place.
struct PaneDropTarget: Equatable {
    let pane: UUID
    /// The side a new pane opens on; nil replaces the pane's session.
    let edge: Edge?
    /// The room it would take, for the highlight.
    let rect: CGRect

    /// How near an edge, as a share of the pane, a drop splits instead of replacing.
    static let edgeZone: CGFloat = 0.25

    /// A lone pane always splits, since showing the session in its place is what a click in the
    /// list does: near the top or bottom it stacks, elsewhere it opens on the nearer side.
    static func at(_ point: CGPoint, in frames: PaneLayout.Frames, splits: Bool) -> PaneDropTarget? {
        guard let (id, r) = frames.panes.first(where: { $0.value.contains(point) }).map({ ($0.key, $0.value) }) else { return nil }
        let dx = (point.x - r.minX) / r.width, dy = (point.y - r.minY) / r.height
        let edges: [(Edge, CGFloat)] = [(.leading, dx), (.trailing, 1 - dx), (.top, dy), (.bottom, 1 - dy)]
        let alone = frames.panes.count == 1
        let nearest: (Edge, CGFloat)? = alone && min(dy, 1 - dy) >= edgeZone
            ? (dx < 0.5 ? .leading : .trailing, 0)
            : edges.min(by: { $0.1 < $1.1 })
        if splits, let (edge, distance) = nearest, alone || distance < edgeZone {
            let across = edge == .leading || edge == .trailing
            let fits = across ? r.width / 2 >= PaneLayout.minPaneWidth : r.height / 2 >= PaneLayout.minPaneHeight
            if fits {
                let half: CGRect = switch edge {
                case .leading: CGRect(x: r.minX, y: r.minY, width: r.width / 2, height: r.height)
                case .trailing: CGRect(x: r.midX, y: r.minY, width: r.width / 2, height: r.height)
                case .top: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2)
                case .bottom: CGRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)
                }
                return PaneDropTarget(pane: id, edge: edge, rect: half)
            }
        }
        return PaneDropTarget(pane: id, edge: nil, rect: r)
    }
}

struct PaneDrop: DropDelegate {
    let frames: PaneLayout.Frames
    /// The window has room for panes, so edges split.
    let splits: Bool
    @Binding var target: PaneDropTarget?
    let perform: @MainActor @Sendable (String, PaneDropTarget) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [SessionDrag.type]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let next = PaneDropTarget.at(info.location, in: frames, splits: splits)
        if next != target { target = next }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { target = nil }

    func performDrop(info: DropInfo) -> Bool {
        let landing = PaneDropTarget.at(info.location, in: frames, splits: splits)
        target = nil
        guard let landing, let provider = info.itemProviders(for: [SessionDrag.type]).first else { return false }
        SessionDrag.load(provider) { id in perform(id, landing) }
        return true
    }
}

/// Shows where a dragged session will go: the half it splits off, or the whole pane it replaces.
struct DropHighlight: View {
    let target: PaneDropTarget

    var body: some View {
        let rect = target.rect.insetBy(dx: Space.s, dy: Space.s)
        RoundedRectangle.rounded(Radius.m)
            .fill(Theme.accent.opacity(0.10))
            .overlay { RoundedRectangle.rounded(Radius.m).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 2) }
            .overlay {
                Label(target.edge == nil ? "Open Here" : "Split", systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                    .glassEffect(.regular, in: .capsule)
            }
            .frame(width: max(rect.width, 0), height: max(rect.height, 0))
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    private var symbol: String {
        switch target.edge {
        case .leading?, .trailing?: "rectangle.split.2x1"
        case .top?, .bottom?: "rectangle.split.1x2"
        case nil: "arrow.down.to.line"
        }
    }
}

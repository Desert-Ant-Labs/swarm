import SwiftUI

/// The workspace's panes, side by side and stacked, with dividers to resize them. Every pane is
/// placed in one flat layer keyed by its id, so splitting or closing one never rebuilds the others.
struct PaneArea: View {
    @Environment(AppModel.self) private var model
    /// A divider being dragged: its split and where it is, saved to the layout when the drag ends.
    @State private var dragging: (split: UUID, fraction: Double)?
    @State private var frames = PaneLayout.Frames()
    /// Where a session dragged over the panes would land.
    @State private var dropTarget: PaneDropTarget?

    /// The panes' own space, which divider drags measure in: the divider moves under the pointer.
    static let space = "panes"

    var body: some View {
        let layout = model.layout
        GeometryReader { geo in
            let frames = layout.frames(in: CGRect(origin: .zero, size: geo.size), dragging: dragging)
            ZStack(alignment: .topLeading) {
                ForEach(layout.panes) { pane in
                    let rect = frames.panes[pane.id] ?? .zero
                    PaneView(pane: pane, focused: pane.id == layout.focused, isSplit: layout.isSplit)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                ForEach(frames.dividers) { divider in
                    PaneDivider(divider: divider,
                                onDrag: { dragging = (divider.id, $0) },
                                onEnd: { fraction in
                                    model.layout.setFraction(fraction, of: divider.id)
                                    dragging = nil
                                })
                }
                if let dropTarget {
                    DropHighlight(target: dropTarget)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .coordinateSpace(.named(Self.space))
            .animation(Motion.quick, value: dropTarget)
            .onDrop(of: [SessionDrag.type], delegate: PaneDrop(frames: frames, splits: model.panesFit, target: $dropTarget) { id, target in
                withAnimation(Motion.gentle) { model.drop(id, on: target.pane, at: target.edge) }
            })
            .onChange(of: frames, initial: true) { self.frames = $1 }
        }
        // Out of hit testing: it only reads presses from the window, and as a hit target it took
        // right-clicks meant for the conversation.
        .background { PanePresses { point in focus(at: point) }.allowsHitTesting(false) }
        .workspaceTitle(titleID)
        .animation(Motion.gentle, value: layout.panes.map(\.id))
    }

    /// The Mac titles the window after the focused session. On iPad the title would sit over the
    /// panes in the middle of the bar, and each pane's header already names its session.
    private var titleID: String? {
        #if os(iOS)
        model.layout.isSplit ? nil : model.selectedID
        #else
        model.selectedID
        #endif
    }

    /// A click or touch anywhere in a pane focuses it, before the pane itself handles it.
    private func focus(at point: CGPoint) {
        guard model.layout.isSplit,
              let hit = frames.panes.first(where: { $0.value.contains(point) })?.key,
              hit != model.layout.focused else { return }
        model.layout.focus(hit)
    }
}

extension EnvironmentValues {
    /// This pane leads the window: the toolbar and app-wide commands like Find act on it.
    @Entry var paneIsFocused = true
    /// The window shows more than one pane.
    @Entry var inSplit = false
}

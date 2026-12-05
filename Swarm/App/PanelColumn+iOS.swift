import SwiftUI

extension View {
    /// The files or screen panel beside the split view, in place of the inspector: iOS gives the
    /// inspector no width to drag, and in a narrow window turns it into a sheet, which a fold of
    /// the Duo left behind, empty, over the session.
    func withPanelColumn<Panel: View>(_ id: String?, @ViewBuilder panel: @escaping (String) -> Panel) -> some View {
        HStack(spacing: 0) {
            self
            if let id {
                panel(id).transition(.move(edge: .trailing))
            }
        }
        .animation(Motion.gentle, value: id)
    }
}

/// The panel in its column, with a handle on its leading edge to drag its width.
/// While dragging, the panel grows over the session or uncovers it, and the session takes its
/// new width once on release: reflowing the thread with every move stuttered.
struct ResizablePanel<Content: View>: View {
    /// The width the panel opened at, and takes on release.
    @Binding var width: CGFloat
    /// The widest it drags to.
    let limit: CGFloat
    @ViewBuilder let content: () -> Content
    /// The panel's width while its edge is dragged; the session keeps its width until release.
    @State private var dragWidth: CGFloat?

    var body: some View {
        let shown = min(width, limit)
        content()
            .environment(\.panelShowsClose, false)
            .frame(width: dragWidth ?? shown)
            .background(Theme.canvas)
            .overlay(alignment: .leading) { Theme.hairline.frame(width: 1).ignoresSafeArea() }
            .overlay(alignment: .leading) {
                ColumnResizeHandle(edge: .leading, width: dragWidth ?? shown,
                                   dragging: { dragWidth = clamped($0) },
                                   ended: { w in
                                       width = clamped(w)
                                       dragWidth = nil
                                   })
            }
            .frame(width: shown, alignment: .trailing)
            .background(Theme.canvas.ignoresSafeArea())
    }

    private func clamped(_ w: CGFloat) -> CGFloat { min(max(w, ColumnLayout.panelMinWidth), limit) }
}

import SwiftUI

extension View {
    /// The app's chrome on every screen: toolbars float as Liquid Glass and content softens under them at the edges.
    func floatingChrome() -> some View {
        self
            #if os(iOS)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            #else
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            #endif
            .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
    }
}

extension View {
    /// A form or list in a sheet, every sheet's: on the canvas, the sheet too, with room between
    /// sections and rows, and the toolbar floating over it. The system's grouped gray never shows.
    func sheetForm() -> some View {
        self
            .scrollContentBackground(.hidden)
            .canvasBackground()
            .presentationBackground(Theme.canvas)
            #if os(iOS)
            .listSectionSpacing(.custom(Space.xl))
            #endif
            .environment(\.defaultMinListRowHeight, 48)
            .contentMargins(.top, Space.s, for: .scrollContent)
            .floatingChrome()
    }
}

extension View {
    /// The app's background behind this view, out to the screen's edges.
    func canvasBackground() -> some View {
        background(Theme.canvas.ignoresSafeArea())
    }

    /// Under a file open to read, out to the window's edges.
    func documentBackground() -> some View {
        background(Theme.document.ignoresSafeArea())
    }

    /// Takes all the room offered, on the canvas: a pane that centers its content.
    func fillsCanvas() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).canvasBackground()
    }
}

extension View {
    /// A list row with no background or separator of its own: notices, spinners, file rows.
    func plainListRow() -> some View {
        listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

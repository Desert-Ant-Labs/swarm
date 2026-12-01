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
    /// A form in a sheet: on the canvas, with room between sections and rows, and the toolbar floating over it.
    func sheetForm() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Theme.canvas.ignoresSafeArea())
            #if os(iOS)
            .listSectionSpacing(.custom(Space.xl))
            #endif
            .environment(\.defaultMinListRowHeight, 48)
            .contentMargins(.top, Space.s, for: .scrollContent)
            .floatingChrome()
    }
}

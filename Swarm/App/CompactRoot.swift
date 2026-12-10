import SwiftUI

/// The phone-width layout: the session on top of the list, which a button or a leading-edge swipe slides out.
/// The shadow sits on a plain shape behind the session, since shadowing the live view redraws it every frame.
struct CompactRoot<Session: View>: View {
    @ViewBuilder var session: () -> Session
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var drag: CGFloat = 0
    /// How far the edge swipe has pulled the session aside.
    @State private var edgeDrag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.width
            let nothingOpen = window.selectedID == nil
            let width = nothingOpen ? full : min(full - ColumnLayout.drawerSessionPeek, ColumnLayout.drawerMaxWidth)
            let open = window.isSessionDrawerOpen || nothingOpen
            let x = min(max((open ? width : 0) + drag + edgeDrag, 0), width)
            let progress = width > 0 ? x / width : 0

            ZStack(alignment: .topLeading) {
                NavigationStack { SessionListView() }
                    .environment(\.sidebarVisible, progress > 0)
                    .frame(width: width)
                    .offset(x: reduceMotion ? 0 : (progress - 1) * 40)
                    .opacity(reduceMotion ? (progress > 0 ? 1 : 0) : 1)

                if !nothingOpen {
                    session()
                        .clipShape(.rounded(progress > 0 ? Radius.l * 2 : 0))
                        .background {
                            RoundedRectangle.rounded(Radius.l * 2)
                                .fill(Theme.canvas)
                                .shadow(color: .black.opacity(0.18 * progress), radius: 24, x: -4)
                                .opacity(progress > 0 ? 1 : 0)
                        }
                        .overlay {
                            if open {
                                Color.clear.contentShape(Rectangle())
                                    .onTapGesture { close() }
                                    .accessibilityLabel("Back to Session")
                            }
                        }
                        .offset(x: x)
                        .ignoresSafeArea()
                }
            }
            .background(Theme.sidebar.ignoresSafeArea())
            .gesture(nothingOpen || !open ? nil : DragGesture(minimumDistance: 10)
                .updating($drag) { v, state, _ in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    state = v.translation.width
                }
                .onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    let end = width + v.predictedEndTranslation.width
                    withAnimation(Motion.gentle) { window.isSessionDrawerOpen = end > width / 2 }
                })
            #if os(iOS)
            .gesture(EdgePan(
                changed: { edgeDrag = max($0, 0) },
                ended: { translation, velocity in
                    let end = translation + velocity * 0.25
                    withAnimation(Motion.gentle) {
                        window.isSessionDrawerOpen = end > width / 2
                        edgeDrag = 0
                    }
                },
                enabled: !nothingOpen && !open))
            #endif
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : Motion.gentle, value: open)
        }
    }

    private func close() {
        withAnimation(Motion.gentle) { window.isSessionDrawerOpen = false }
    }
}

import SwiftUI

/// Where the composer goes on a device folded part way like a book: wholly below the crease
/// when there's room above the keyboard, otherwise wholly above it, never on it.
struct CreaseFit: Equatable {
    var maxHeight: CGFloat?
    var lift: CGFloat = 0
    /// The composer as one row, to fit the strip below the crease.
    var compact = false

    init() {}

    /// The conversation's frame in the window and the crease, read from its geometry.
    struct Area: Equatable {
        var frame: CGRect = .zero
        var safeBottom: CGFloat = 0
        var fold: CGRect?
    }

    #if os(iOS)
    static func area(_ proxy: GeometryProxy) -> Area {
        var fold: CGRect?
        if #available(iOS 27.1, *) {
            fold = proxy.reservedRegions(kind: .division)
                .first(where: { $0.isActive && $0.frame.width > $0.frame.height })?.frame
        }
        return Area(frame: proxy.frame(in: .global), safeBottom: proxy.safeAreaInsets.bottom, fold: fold)
    }

    /// `keyboard` is how far the keyboard reaches up into the conversation.
    init(_ space: Area, keyboard: CGFloat) {
        guard let fold = space.fold else { return }
        let bottom = space.frame.height - max(space.safeBottom, keyboard)
        guard fold.minY < bottom, fold.maxY > 0 else { return }
        let below = bottom - fold.maxY - Space.s
        if below >= 60 {
            maxHeight = below
            compact = true
        } else {
            lift = bottom - fold.minY + Space.s
        }
    }
    #endif
}

#if os(iOS)
/// The docked keyboard's top in window coordinates, from UIKit's notifications. The composer
/// is placed from this instead of SwiftUI's keyboard safe area, which on the iPhone Duo kept
/// a stale height: the composer sat behind the keyboard, and stayed raised after it closed.
@Observable @MainActor
final class KeyboardFrame {
    static let shared = KeyboardFrame()
    /// Nil while the keyboard is hidden, floating or undocked.
    private(set) var top: CGFloat?

    private init() {
        let names = [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification,
                     UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
                let hiding = note.name == UIResponder.keyboardWillHideNotification || note.name == UIResponder.keyboardDidHideNotification
                let screen = (note.object as? UIScreen)?.bounds.height
                MainActor.assumeIsolated { KeyboardFrame.shared.update(end: end, hiding: hiding, screen: screen, duration: duration) }
            }
        }
    }

    private func update(end: CGRect?, hiding: Bool, screen: CGFloat?, duration: Double?) {
        let height = screen ?? UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.height }.first ?? 0
        var new: CGFloat?
        if !hiding, let end, end.height > 0, end.maxY >= height - 1, end.minY < height { new = end.minY }
        guard new != top else { return }
        withAnimation(.smooth(duration: max(duration ?? 0.25, 0.15))) { top = new }
    }
}
#endif

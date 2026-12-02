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
    /// Nil while the keyboard is hidden, floating or undocked. While you drag the conversation,
    /// the layout guide's lower top wins, so the composer follows the keyboard down with your finger.
    /// At rest, the higher of the two: on the iPhone Duo the notified frame left out the
    /// keyboard's top row, which covered the composer's buttons.
    var top: CGFloat? {
        guard let resting else { return nil }
        guard let guide else { return resting }
        return dragging ? max(resting, guide) : min(resting, guide)
    }
    /// Where the notifications last put the keyboard.
    private var resting: CGFloat?
    /// The keyboard layout guide's top, which moves during an interactive dismissal.
    private var guide: CGFloat?
    private var dragging = false
    private var dragEnd: Task<Void, Never>?

    /// Set while a scroll view that dismisses the keyboard interactively is under your finger.
    /// Held a moment after, until the keyboard's own notification says where it ends up.
    func setDragging(_ on: Bool) {
        dragEnd?.cancel()
        if on { dragging = true; return }
        dragEnd = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { dragging = false }
        }
    }

    fileprivate func setGuide(_ top: CGFloat) {
        if guide != top { guide = top }
    }

    private init() {
        let names = [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification,
                     UIResponder.keyboardWillHideNotification, UIResponder.keyboardDidHideNotification]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
                let hiding = note.name == UIResponder.keyboardWillHideNotification || note.name == UIResponder.keyboardDidHideNotification
                let screen = note.object as? UIScreen
                MainActor.assumeIsolated { KeyboardFrame.shared.update(end: end, hiding: hiding, screen: screen, duration: duration) }
            }
        }
    }

    /// The frame comes in the screen's coordinates; the conversation measures itself in its
    /// window's, which differ where the window doesn't fill the screen, as on the iPhone Duo.
    private func update(end: CGRect?, hiding: Bool, screen: UIScreen?, duration: Double?) {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { screen == nil || $0.screen === screen }?.keyWindow
        let height = screen?.bounds.height ?? window?.bounds.height ?? 0
        var new: CGFloat?
        if !hiding, let end, end.height > 0, end.maxY >= height - 1, end.minY < height {
            new = window.map { $0.convert(end, from: $0.screen.coordinateSpace).minY } ?? end.minY
        }
        guard new != resting else { return }
        withAnimation(.smooth(duration: max(duration ?? 0.25, 0.15))) { resting = new }
    }
}

/// Reports the keyboard layout guide's top to `KeyboardFrame` as it moves, so a drag that
/// dismisses the keyboard can move the composer with it.
struct KeyboardGuideReader: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let probe = Probe()
        probe.translatesAutoresizingMaskIntoConstraints = false
        probe.isUserInteractionEnabled = false
        view.addSubview(probe)
        NSLayoutConstraint.activate([
            probe.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            probe.widthAnchor.constraint(equalToConstant: 1),
            probe.heightAnchor.constraint(equalToConstant: 1),
            probe.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}

    private final class Probe: UIView {
        override var center: CGPoint { didSet { report() } }
        override var frame: CGRect { didSet { report() } }
        override func didMoveToWindow() { super.didMoveToWindow(); report() }

        private func report() {
            guard let window, let superview else { return }
            KeyboardFrame.shared.setGuide(superview.convert(frame, to: window).maxY)
        }
    }
}
#endif

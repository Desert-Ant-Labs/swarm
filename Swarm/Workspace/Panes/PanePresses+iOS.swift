import SwiftUI
import UIKit

/// Reports every touch that starts in the window, in this view's space, without taking it from
/// the view under it: terminals and text views handle their own touches and SwiftUI never sees them.
struct PanePresses: UIViewRepresentable {
    let action: (CGPoint) -> Void

    func makeUIView(context: Context) -> PressView {
        let view = PressView()
        view.action = action
        return view
    }

    func updateUIView(_ view: PressView, context: Context) { view.action = action }

    final class PressView: UIView {
        var action: (CGPoint) -> Void = { _ in }
        private lazy var recognizer = TouchDown(target: self, action: #selector(pressed))

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }

        @objc private func pressed(_ recognizer: UIGestureRecognizer) {
            let point = recognizer.location(in: self)
            if bounds.contains(point) { action(point) }
        }
    }

    /// Recognizes as a touch begins and never holds up, cancels or blocks any other recognizer.
    final class TouchDown: UIGestureRecognizer, UIGestureRecognizerDelegate {
        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            state = .recognized
        }

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

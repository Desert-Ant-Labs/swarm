import SwiftUI
import UIKit

/// A sideways flick to the next or previous session, as a UIKit swipe so it only fires on a clear flick.
/// The swipe is off while typing (drags move the cursor), near the leading edge (the list's swipe) and over horizontal scrollers.
struct SessionSwipe: UIGestureRecognizerRepresentable {
    /// Left goes to the next session, right to the previous.
    let direction: UISwipeGestureRecognizer.Direction
    var action: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UISwipeGestureRecognizer {
        let swipe = UISwipeGestureRecognizer()
        swipe.direction = direction
        swipe.delegate = context.coordinator
        return swipe
    }

    func handleUIGestureRecognizerAction(_ swipe: UISwipeGestureRecognizer, context: Context) {
        if swipe.state == .ended { action() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if UIResponder.current is UITextInput { return false }
            guard let window = g.view?.window else { return true }
            return touch.location(in: window).x > 24
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            if let scroll = other.view as? UIScrollView,
               scroll.contentSize.width > scroll.bounds.width + 1 { return false }
            return true
        }
    }
}
extension UIResponder {
    /// The first responder, found by sending an action to nil that the responder answers.
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(reportAsCurrent), to: nil, from: nil, for: nil)
        return found
    }
    private static weak var found: UIResponder?
    @objc private func reportAsCurrent() { UIResponder.found = self }
}

import SwiftUI
import AppKit

/// Reports every mouse down in the window, in this view's space, before the view under it
/// handles it: terminals and text views take their own clicks and SwiftUI never sees them.
struct PanePresses: NSViewRepresentable {
    let action: (CGPoint) -> Void

    func makeNSView(context: Context) -> PressView {
        let view = PressView()
        view.action = action
        return view
    }

    func updateNSView(_ view: PressView, context: Context) { view.action = action }

    static func dismantleNSView(_ view: PressView, coordinator: ()) { view.stopWatching() }

    final class PressView: NSView {
        var action: (CGPoint) -> Void = { _ in }
        private var monitor: Any?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                if let self, let window = self.window, event.window === window {
                    let point = self.convert(event.locationInWindow, from: nil)
                    if self.bounds.contains(point) { self.action(point) }
                }
                return event
            }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

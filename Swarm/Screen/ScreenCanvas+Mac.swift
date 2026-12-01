import SwiftUI
import AppKit
import RoyalVNCKit

/// The remote screen on the Mac, using RoyalVNCKit's framebuffer view for drawing and input.
/// The pointer and keyboard arguments only matter on iOS.
struct ScreenCanvas: NSViewRepresentable {
    let session: ScreenSession
    var cursorMode: Bool
    var showsKeyBar: Bool
    var secureKeys: Bool
    @Binding var keyboard: Bool

    func makeNSView(context: Context) -> Holder { Holder() }

    func updateNSView(_ holder: Holder, context: Context) {
        holder.show(session)
    }

    static func dismantleNSView(_ holder: Holder, coordinator: ()) {
        holder.clear()
    }

    /// Holds the framebuffer view, recreated when the remote screen changes size.
    final class Holder: NSView {
        private var generation = -1
        private var screen: VNCCAFramebufferView?
        private weak var session: ScreenSession?

        func show(_ session: ScreenSession) {
            self.session = session
            guard session.generation != generation,
                  let framebuffer = session.framebuffer,
                  let connection = session.connection,
                  let delegate = session.delegate else { return }
            generation = session.generation
            screen?.removeFromSuperview()
            let view = VNCCAFramebufferView(frame: bounds, framebuffer: framebuffer,
                                            connection: connection, connectionDelegate: delegate)
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            screen = view
            window?.makeFirstResponder(view)
            hug(framebuffer.cgSize)
        }

        /// Sizes the window to the remote screen's shape, as large as fits but never past one pixel per point.
        private func hug(_ size: CGSize) {
            guard let window, let content = window.contentView, size.width > 0, size.height > 0 else { return }
            let extra = CGSize(width: content.bounds.width - bounds.width, height: content.bounds.height - bounds.height)
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            let titleBar = window.frame.height - content.bounds.height
            let room = CGSize(width: visible.width * 0.92 - extra.width,
                              height: visible.height * 0.92 - titleBar - extra.height)
            let scale = min(room.width / size.width, room.height / size.height, 1)
            let picture = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            window.setContentSize(CGSize(width: picture.width + extra.width, height: picture.height + extra.height))
            if extra == .zero { window.contentAspectRatio = size }
            window.center()
        }

        func clear() {
            screen?.removeFromSuperview()
            screen = nil
            session?.reclaimDelegate()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let screen { window?.makeFirstResponder(screen) }
        }
    }
}

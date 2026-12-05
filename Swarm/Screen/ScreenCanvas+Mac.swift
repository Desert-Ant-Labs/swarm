import SwiftUI
import AppKit
import RoyalVNCKit
import ApplicationServices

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
            if window?.isKeyWindow == true { window?.makeFirstResponder(view) }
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

        /// The remote screen has the keyboard only while its window is key. RoyalVNCKit turns the
        /// Mac's system shortcuts off while its view has the keyboard and back on when it loses
        /// it, but not when the window stops being key, which left ⌘Space off in Swarm's other
        /// windows.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            if let screen, window.isKeyWindow { window.makeFirstResponder(screen) }
            NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey),
                                                   name: NSWindow.didResignKeyNotification, object: window)
        }

        @objc private func windowBecameKey() {
            if let screen { window?.makeFirstResponder(screen) }
        }

        @objc private func windowResignedKey() {
            if let screen, window?.firstResponder === screen { window?.makeFirstResponder(nil) }
        }
    }
}

/// Asks for Accessibility, which macOS requires before Swarm may send system shortcuts such as
/// ⌘Space and ⌘Tab to the remote Mac. Shown only until it's allowed.
struct SystemShortcutsButton: View {
    let host: String
    @State private var allowed = AXIsProcessTrusted()

    var body: some View {
        if !allowed {
            Button("Allow System Shortcuts", systemImage: "command") {
                // Shows macOS's own prompt, with a button to the Accessibility list in System Settings.
                // The key is spelled out: the imported constant is a mutable global, which Swift 6 refuses.
                allowed = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            .help("Send ⌘Space, ⌘Tab and other system shortcuts to \(host). macOS asks you to allow Swarm in Accessibility first.")
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                allowed = AXIsProcessTrusted()
            }
        }
    }
}

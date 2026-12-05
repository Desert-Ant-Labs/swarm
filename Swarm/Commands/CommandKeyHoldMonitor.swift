import Foundation
#if os(iOS)
import GameController
import UIKit
#else
import AppKit
#endif

/// Whether Command is held on its own, for the list's shortcut hints; only after a short hold, and any other key cancels.
/// iOS reads the hardware keyboard through GameController, since the terminal or composer usually has the keys.
@MainActor
final class CommandKeyHoldMonitor {
    static let shared = CommandKeyHoldMonitor()
    var onChange: ((Bool) -> Void)?

    private var down = false
    private var held = false { didSet { if held != oldValue { onChange?(held) } } }
    private var pending: Task<Void, Never>?

    private init() {
        #if os(iOS)
        NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { note in
            // Delivered on the main queue, where it's used, so the keyboard never crosses threads.
            nonisolated(unsafe) let keyboard = note.object as? GCKeyboard
            MainActor.assumeIsolated { self.watch(keyboard) }
        }
        watch(GCKeyboard.coalesced)
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.reset() }
        }
        #else
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.reset() }
        }
        NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            if event.type == .keyDown {
                self.otherKey()
            } else {
                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                self.command(mods == .command)
            }
            return event
        }
        #endif
    }

    #if os(iOS)
    private func watch(_ keyboard: GCKeyboard?) {
        guard let input = keyboard?.keyboardInput else { return }
        input.keyChangedHandler = { input, _, code, pressed in
            let command = input.button(forKeyCode: .leftGUI)?.isPressed == true
                || input.button(forKeyCode: .rightGUI)?.isPressed == true
            Task { @MainActor in
                if code == .leftGUI || code == .rightGUI {
                    self.command(command)
                } else if pressed {
                    self.otherKey()
                }
            }
        }
    }
    #endif

    private func command(_ isDown: Bool) {
        guard isDown != down else { return }
        down = isDown
        pending?.cancel()
        if isDown {
            pending = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, self.down else { return }
                self.held = true
            }
        } else {
            held = false
        }
    }

    private func reset() {
        pending?.cancel()
        down = false
        held = false
    }

    private func otherKey() {
        pending?.cancel()
        held = false
    }
}

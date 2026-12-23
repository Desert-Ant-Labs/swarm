import Foundation
#if DEBUG && os(macOS)
import AppKit

/// Debug launch shortcuts on the Mac, driven by `DebugFlag`, for reproducing problems in
/// an off-screen copy. Off-screen frames aren't autosaved, since the real app shares the defaults.
enum DebugLaunch {
    /// Keeps re-selecting the opened session, since attention can move the selection.
    @MainActor static var keepSelected = true
    /// Draws each window, sheets included, to `<name>-<n>.png` (or `window-<n>.png`) in a folder of
    /// the sandbox's tmp, for a check where screencapture lacks Screen Recording.
    @MainActor static func snapshot(to folder: String, name: String = "window") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(folder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var frames = ""
        defer { try? frames.write(to: dir.appendingPathComponent("\(name)-frames.txt"), atomically: true, encoding: .utf8) }
        for (n, window) in NSApp.windows.enumerated() where window.isVisible && window.frame.width > 150 {
            frames += "\(n) \(type(of: window)) \(NSStringFromRect(window.frame)) sheet=\(window.isSheet)\n"
            let url = dir.appendingPathComponent("\(name)-\(n).png")
            // As the window server composes it, with glass and vibrancy, which an app may read of
            // its own windows. Loaded by name, since the SDK no longer declares it.
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
               let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue(),
               image.width > 1 {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                continue
            }
            // The frame view draws the title bar and toolbar too.
            guard let view = window.contentView?.superview ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    @MainActor static func apply(to model: AppModel) {
        if DebugFlag.printScan.isSet {
            print(HostScan.command(host: "", sockets: [], log: .from(nil)).shellLine)
            exit(0)
        }
        if DebugFlag.offscreen.isSet {
            Task { @MainActor in
                for _ in 0..<40 {
                    // Not an open menu, which would be stretched to the window's size.
                    for w in NSApp.windows where w.frame.minX > -5000 && w.canBecomeMain {
                        w.setFrameAutosaveName("")
                        w.isRestorable = false
                        w.setFrame(NSRect(x: CGFloat(Double(DebugFlag.x.value ?? "") ?? -9000), y: 80,
                                          width: CGFloat(Double(DebugFlag.width.value ?? "") ?? 1600),
                                          height: CGFloat(Double(DebugFlag.height.value ?? "") ?? 1000)), display: true)
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        if let folder = DebugFlag.snapshot.value {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(12))
                snapshot(to: folder)
            }
        }
        if DebugFlag.activate.isSet {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                NSApp.activate()
                NSApp.windows.first { $0.frame.width > 800 }?.makeKeyAndOrderFront(nil)
            }
        }
        if DebugFlag.traceFocus.isSet {
            Task { @MainActor in
                var last = ""
                let end = Date.now.addingTimeInterval(120)
                while Date.now < end {
                    let r = NSApp.keyWindow?.firstResponder
                    let now = r.map { String(describing: type(of: $0)) + " " + String(UInt(bitPattern: ObjectIdentifier($0).hashValue), radix: 16) } ?? "nil"
                    if now != last { NSLog("SWARMDEBUG focus %@", now); last = now }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
        }
        guard let id = DebugFlag.open.value else { return }
        if model.session(id: id) == nil {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(20))
                if model.session(id: id) == nil { NSLog("SWARMDEBUG sessions %@", model.visibleSessions.map(\.id).joined(separator: " ")) }
            }
        }
        Task { @MainActor in
            for _ in 0..<160 where model.session(id: id) == nil {
                try? await Task.sleep(for: .milliseconds(250))
            }
            model.selectedID = id
            if DebugFlag.chatRoundTrip.isSet || DebugFlag.answer.isSet, let s = model.session(id: id) {
                Task { @MainActor in
                    var conversation: Conversation?
                    for _ in 0..<120 where conversation == nil {
                        try? await Task.sleep(for: .milliseconds(250))
                        conversation = model.existingConversation(for: s)
                    }
                    guard let conversation else { NSLog("SWARMDEBUG no conversation for %@", id); return }
                    if let folder = DebugFlag.chatRoundTrip.value { await ChatSettingsRoundTrip.run(conversation, folder: folder) }
                    if let answer = DebugFlag.answer.value { await ChatSettingsRoundTrip.answer(conversation, with: answer) }
                }
            }
            Task { @MainActor in
                for _ in 0..<60 where keepSelected { if model.selectedID != id { model.selectedID = id }; try? await Task.sleep(for: .seconds(2)) }
            }
            if let start = DebugFlag.files.value {
                try? await Task.sleep(for: .seconds(3))
                model.files.browseFiles(for: id, from: start)
                if let note = DebugFlag.notice.value { model.files.panelNotice[id] = note }
            }
            if let target = DebugFlag.clickLink.value {
                try? await Task.sleep(for: .seconds(Double(DebugFlag.clickDelay.value ?? "") ?? 20))
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 800 }) else { return }
                func find(_ e: Any, depth: Int = 0) -> NSRect? {
                    guard depth < 80, let obj = e as? NSObject else { return nil }
                    let role = obj.value(forKey: "accessibilityRole") as? String
                    let label = ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"]
                        .compactMap { obj.responds(to: NSSelectorFromString($0)) ? obj.value(forKey: $0) as? String : nil }
                        .joined(separator: " ")
                    if role == NSAccessibility.Role.link.rawValue, label.contains(target),
                       let f = obj.value(forKey: "accessibilityFrame") as? NSRect { return f }
                    let kids = obj.responds(to: NSSelectorFromString("accessibilityChildren"))
                        ? (obj.value(forKey: "accessibilityChildren") as? [Any] ?? []) : []
                    for c in kids { if let r = find(c, depth: depth + 1) { return r } }
                    return nil
                }
                guard let frame = find(w) else { NSLog("SWARMDEBUG no link %@", target); return }
                let inWindow = w.convertFromScreen(frame)
                let p = NSPoint(x: inWindow.midX, y: inWindow.midY)
                NSLog("SWARMDEBUG clicking link at %@", NSStringFromPoint(p))
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        w.sendEvent(e)
                    }
                }
                NSLog("SWARMDEBUG clicked link")
            }
            if let file = DebugFlag.openFile.value, let s = model.session(id: id),
               let host = model.hosts.host(named: s.host) {
                try? await Task.sleep(for: .seconds(2))
                NSLog("SWARMDEBUG opening %@", file)
                model.files.open(file: file, for: id, host: host)
                if let other = DebugFlag.switchTo.value, let s2 = model.session(id: other),
                   let host2 = model.hosts.host(named: s2.host) {
                    try? await Task.sleep(for: .seconds(8))
                    if let f2 = DebugFlag.switchFile.value { model.files.open(file: f2, for: other, host: host2) }
                    keepSelected = false
                    model.selectedID = other
                    NSLog("SWARMDEBUG switched to %@", other)
                }
            }
            if let click = DebugFlag.click.value {
                let n = click.split(separator: ",").compactMap { Double($0) }
                try? await Task.sleep(for: .seconds(n.count > 2 ? n[2] : 12))
                if n.count >= 2, let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 800 }) {
                    let p = NSPoint(x: n[0], y: w.frame.height - n[1])
                    NSLog("SWARMDEBUG click %@ in %@", NSStringFromPoint(p), w)
                    func event(_ type: NSEvent.EventType) -> NSEvent? {
                        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                    }
                    // From the run loop, not this task: an open menu runs a loop of its own, and
                    // the main queue, with the snapshot on it, stands still under a task's.
                    RunLoop.main.perform(inModes: [.common]) {
                        MainActor.assumeIsolated {
                            if let up = event(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
                            if let down = event(.leftMouseDown) { w.sendEvent(down) }
                        }
                    }
                    NSLog("SWARMDEBUG clicked")
                }
            }
        }
    }
}
#endif

import SwiftUI
import QuickLook

/// The system's Markup (Quick Look) to draw on an image before it's sent.
/// Hands back the marked-up image, or nothing when left unchanged.
@MainActor
enum ImageMarkup {
    static func edit(_ image: PastedImage, onDone: @escaping (PastedImage) -> Void) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("markup-\(UUID().uuidString)")
            .appendingPathExtension(image.ext)
        guard (try? image.data.write(to: url)) != nil else { return }
        let session = Session(url: url, original: image.data, onDone: onDone)
        current = session
        session.start()
    }

    /// The open editor, kept alive while it's up.
    fileprivate static var current: Session?

    /// Quick Look calls most of its delegate on the main thread, but the protocol isn't marked so.
    /// The save after editing comes on a background queue: that one hops to the main actor.
    @MainActor
    fileprivate final class Session: NSObject, QLPreviewControllerDataSource, @preconcurrency QLPreviewControllerDelegate {
        let url: URL
        let original: Data
        let onDone: (PastedImage) -> Void
        private var dismissed = false
        private var saved = false
        private var finished = false

        init(url: URL, original: Data, onDone: @escaping (PastedImage) -> Void) {
            self.url = url
            self.original = original
            self.onDone = onDone
        }

        func start() {
            let preview = QLPreviewController()
            preview.dataSource = self
            preview.delegate = self
            guard let root = UIApplication.shared.connectedScenes
                .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first else { return }
            var top = root
            while let next = top.presentedViewController { top = next }
            top.present(preview, animated: true)
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }

        func previewController(_ controller: QLPreviewController, editingModeFor previewItem: QLPreviewItem) -> QLPreviewItemEditingMode {
            .updateContents
        }

        /// Quick Look often saves the drawing after it's gone from the screen, so closing waits briefly for this save.
        nonisolated func previewController(_ controller: QLPreviewController, didUpdateContentsOf previewItem: QLPreviewItem) {
            // Quick Look's file coordinator calls this off the main thread; checking the main
            // actor here crashed the app as you confirmed the edit.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.saved = true
                    if self.dismissed { self.finish() }
                }
            }
        }

        func previewControllerDidDismiss(_ controller: QLPreviewController) {
            dismissed = true
            if saved { finish(); return }
            Task {
                try? await Task.sleep(for: .seconds(2))
                finish()
            }
        }

        /// The file as Markup left it, if it changed.
        private func finish() {
            guard !finished else { return }
            finished = true
            let edited = try? Data(contentsOf: url)
            try? FileManager.default.removeItem(at: url)
            ImageMarkup.current = nil
            guard let edited, edited != original else { return }
            onDone(PastedImage(data: edited, ext: Self.kind(of: edited) ?? url.pathExtension,
                               preview: PlatformImage(data: edited)))
        }

        /// The type of what Markup saved, which may differ from the original's.
        private static func kind(of data: Data) -> String? {
            if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
            if data.starts(with: [0xFF, 0xD8]) { return "jpg" }
            if data.count > 12, data[4..<12] == Data("ftypheic".utf8) { return "heic" }
            return nil
        }
    }
}

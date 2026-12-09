#if os(iOS)
import Photos
import SwiftUI

/// Saves photos and videos to the Photos library, with add-only access: Swarm never reads it.
@MainActor
enum PhotoLibrary {
    /// Adds the files at once, a success tap when they're in. Without access, opens Swarm's
    /// settings, since iOS asks only the first time.
    static func save(_ files: [URL]) async {
        guard !files.isEmpty else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            if status == .denied || status == .restricted, let settings = URL(string: UIApplication.openSettingsURLString) {
                await UIApplication.shared.open(settings)
            }
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in files {
                    let isVideo = FileKind(name: url.lastPathComponent) == .video
                    PHAssetCreationRequest.forAsset().addResource(with: isVideo ? .video : .photo, fileURL: url, options: nil)
                }
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            // Photos turns down formats it doesn't take, such as some BMPs.
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}

/// Save to Photos, in a photo's or video's menu.
struct SaveToPhotosButton: View {
    let host: Host
    let path: String

    var body: some View {
        Button("Save to Photos", systemImage: "photo.badge.arrow.down") {
            Task { await FileDownload.saveToPhotos([path], on: host) }
        }
    }
}
#endif

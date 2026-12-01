import Foundation

extension URL {
    /// Whether an untrusted link may leave the app: only web and mail links may.
    var isSafeToOpenExternally: Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return ["http", "https", "mailto"].contains(scheme)
    }
}

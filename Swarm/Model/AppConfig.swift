import Foundation

/// What this build was set up with: the app's identifier and the `.env` values that `scripts/setup.sh` turns into Info.plist keys.
enum AppConfig {
    /// The iPhone app's bundle identifier, which the Mac app (`.mac`) shares for keychain items and logs.
    static let appID: String = {
        let id = Bundle.main.bundleIdentifier ?? "com.desertant.swarm"
        return id.hasSuffix(".mac") ? String(id.dropLast(4)) : id
    }()

    /// An Info.plist value, nil when missing or empty.
    static func string(_ key: String) -> String? {
        let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return value.isEmpty ? nil : value
    }

    /// The machines this build starts with, from SwarmHosts: comma-separated names with optional extra sockets (`studio:reachy`).
    static var hosts: [Host] {
        let suffix = string("SwarmHostSuffix").map { $0.hasPrefix(".") ? $0 : "." + $0 } ?? ""
        return (string("SwarmHosts") ?? "").split(separator: ",").compactMap { entry in
            let parts = entry.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard let name = parts.first else { return nil }
            return Host(name: name, address: name + suffix, sockets: Array(parts.dropFirst()))
        }
    }

    /// The real home folder, not the Mac sandbox's container.
    static var realHome: String {
        if let dir = getpwuid(getuid())?.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }
}

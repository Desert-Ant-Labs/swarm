import Foundation
import Security
import Crypto
import NIOSSH
#if os(iOS)
import UIKit
#endif

/// This device's own SSH key: a P-256 key made in the Secure Enclave, so it can't be copied
/// off the device. One per device, so each can be revoked alone. Usable after the first
/// unlock, so background refreshes still connect. The simulator, without an enclave, keeps
/// a plain P-256 key in this device's keychain.
enum DeviceKey {
    private static let service = AppConfig.appID + ".device-key"
    private static let account = "default"
    private static let lock = NSLock()

    /// The private key, made on first use.
    static func privateKey() throws -> NIOSSHPrivateKey {
        lock.lock()
        defer { lock.unlock() }
        if let stored = read() { return try load(stored) }
        let made = try make()
        write(made)
        return try load(made)
    }

    /// `ecdsa-sha2-nistp256 AAAA…`, without a comment.
    static func publicKey() throws -> String {
        String(openSSHPublicKey: try privateKey().publicKey)
    }

    /// The key's base64 part, used to find its line in `authorized_keys`.
    static func publicBlob() throws -> String {
        let parts = try publicKey().split(separator: " ")
        return parts.count > 1 ? String(parts[1]) : ""
    }

    /// The public key with its name, as it goes in `authorized_keys`: `… swarm 2026-12-01 Sam's iPhone`.
    @MainActor static func publicLine() throws -> String {
        try publicKey() + " " + AccessLine.comment(date: createdDay, name: deviceName)
    }

    /// Whether the key is stored in the Secure Enclave.
    static var inEnclave: Bool { read()?.first == Kind.enclave.rawValue }

    /// Throws the key away; the next connect makes a new one, which needs allowing again.
    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        SecItemDelete(query() as CFDictionary)
        UserDefaults.standard.removeObject(forKey: DefaultsKey.deviceKeyCreated)
    }

    // MARK: - Naming

    /// The day the key was made, saved in UserDefaults.
    static var createdDay: String {
        if let day = UserDefaults.standard.string(forKey: DefaultsKey.deviceKeyCreated) { return day }
        let day = Date.now.formatted(.iso8601.year().month().day())
        UserDefaults.standard.set(day, forKey: DefaultsKey.deviceKeyCreated)
        return day
    }

    /// "Sam's MacBook Pro" on a Mac; on iPhone and iPad, which don't share their names,
    /// the owner's name the Mac saved in iCloud Keychain and the kind of device.
    @MainActor static var deviceName: String {
        #if os(macOS)
        let name = Foundation.Host.current().localizedName ?? "Mac"
        if let first = NSFullUserName().split(separator: " ").first {
            SyncedKeychain.write(String(first), service: AppConfig.appID + ".owner", account: "default")
        }
        return name
        #else
        let model = UIDevice.current.model
        guard let owner = SyncedKeychain.read(service: AppConfig.appID + ".owner", account: "default"), !owner.isEmpty else { return model }
        return "\(owner)'s \(model)"
        #endif
    }

    // MARK: - Storage

    private enum Kind: UInt8 { case software = 0, enclave = 1 }

    private static func make() throws -> Data {
        if SecureEnclave.isAvailable {
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error) else {
                throw error!.takeRetainedValue() as Error
            }
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
            return Data([Kind.enclave.rawValue]) + key.dataRepresentation
        }
        return Data([Kind.software.rawValue]) + P256.Signing.PrivateKey().rawRepresentation
    }

    private static func load(_ stored: Data) throws -> NIOSSHPrivateKey {
        let body = stored.dropFirst()
        if stored.first == Kind.enclave.rawValue {
            return NIOSSHPrivateKey(secureEnclaveP256Key: try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: Data(body)))
        }
        return NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: body))
    }

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    private static func read() -> Data? {
        var q = query()
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    private static func write(_ data: Data) {
        SecItemDelete(query() as CFDictionary)
        var q = query()
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

/// A Swarm key's line in `authorized_keys`, and the shell that adds, lists and removes them.
/// scripts/keys.sh writes the same lines.
enum AccessLine {
    /// Everything off (`restrict`), then a terminal and tunnels back on: tailnet addresses only,
    /// local tunnels only to screen sharing, and remote ones only to port 1, which only root can open.
    static let options = #"restrict,pty,port-forwarding,from="100.64.0.0/10,fd7a:115c:a1e0::/48,127.0.0.1,::1",permitopen="127.0.0.1:5900",permitopen="localhost:5900",permitlisten="127.0.0.1:1""#

    static func comment(date: String, name: String) -> String {
        "swarm \(date) \(name.replacingOccurrences(of: "\n", with: " "))"
    }

    private static let file = "$HOME/.ssh/authorized_keys"

    /// Adds the key, replacing its line when the key is there with other options. Running it
    /// twice leaves one line, so a retry is safe.
    static func add(_ publicLine: String) -> RemoteCommand<Void> {
        let blob = publicLine.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let line = options + " " + publicLine
        return RemoteCommand(.script("""
        umask 077; mkdir -p "$HOME/.ssh"; f=\(file); touch "$f"
        grep -qxF \(shellQuoted(line)) "$f" && exit 0
        grep -vF \(shellQuoted(blob)) "$f" > "$f.swarm-new"; printf '%s\\n' \(shellQuoted(line)) >> "$f.swarm-new"
        cat "$f.swarm-new" > "$f"; rm -f "$f.swarm-new"
        """), retry: .idempotent)
    }

    /// Removes every line holding the key, keeping the file itself (and its link, if it is one).
    static func remove(blob: String) -> RemoteCommand<Void> {
        RemoteCommand(.script("""
        f=\(file); [ -f "$f" ] || exit 0
        grep -vF \(shellQuoted(blob)) "$f" > "$f.swarm-new"; cat "$f.swarm-new" > "$f"; rm -f "$f.swarm-new"
        """), retry: .idempotent)
    }

    /// Every key on the host.
    static let list = RemoteCommand(.script("cat \(file) 2>/dev/null"), retry: .idempotent, parse: parse)

    struct Entry: Hashable, Sendable {
        var type: String
        var blob: String
        var comment: String
        var isSwarm: Bool { comment.hasPrefix("swarm ") }
        /// "Sam's iPhone" from "swarm 2026-12-01 Sam's iPhone".
        var name: String {
            guard isSwarm else { return comment.isEmpty ? type : comment }
            let rest = comment.dropFirst("swarm ".count)
            return rest.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? String(rest)
        }
        var date: String? {
            isSwarm ? comment.dropFirst("swarm ".count).split(separator: " ").first.map(String.init) : nil
        }
    }

    private static let types: Set<String> = ["ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384",
                                             "ecdsa-sha2-nistp521", "sk-ssh-ed25519@openssh.com", "sk-ecdsa-sha2-nistp256@openssh.com"]

    /// The keys in an `authorized_keys` file, past any options before them.
    static func parse(_ text: String) -> [Entry] {
        text.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard let i = words.firstIndex(where: { types.contains($0) }), i + 1 < words.count else { return nil }
            return Entry(type: words[i], blob: words[i + 1], comment: words[(i + 2)...].joined(separator: " "))
        }
    }
}

import Foundation
import Crypto
import Citadel
import NIOSSH
import Observation

/// The old shared key, synced through iCloud Keychain: still offered after this device's own
/// key until it's removed, so devices from before device keys can still connect.
@MainActor
@Observable
final class KeyStore {
    private(set) var summary: KeySummary?

    struct KeySummary: Equatable {
        var kind: String
        var fingerprint: String
        var publicKey: String?
    }

    enum KeyError: LocalizedError {
        case unreadable, unsupported, encrypted
        var errorDescription: String? {
            switch self {
            case .unreadable: "That doesn't look like an OpenSSH private key. It should start with -----BEGIN OPENSSH PRIVATE KEY-----."
            case .unsupported: "Only ed25519 and RSA keys are supported."
            case .encrypted: "This key has a passphrase. Enter it to import."
            }
        }
    }

    private static let service = AppConfig.appID + ".ssh-key"
    private static let account = "default"
    private static let passAccount = "default.passphrase"

    init() {
        if let text = Self.read(Self.account) {
            summary = try? Self.describe(text, passphrase: Self.read(Self.passAccount))
        }
    }

    var hasKey: Bool { summary != nil }

    func removeKey() {
        Self.delete(Self.account)
        Self.delete(Self.passAccount)
        summary = nil
    }

    /// The key as a plain value, so the connection pool never reads this store off the main actor.
    func credential() -> Credential? {
        guard let text = Self.read(Self.account) else { return nil }
        return Credential(text: text, passphrase: Self.read(Self.passAccount))
    }

    struct Credential: Sendable {
        let text: String
        let passphrase: String?

        /// The key for the handshake, parsed on every call to keep it out of long-lived memory.
        func privateKey() throws -> NIOSSHPrivateKey {
            let pass = passphrase.map { Data($0.utf8) }
            if let key = try? Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: pass) {
                return NIOSSHPrivateKey(ed25519Key: key)
            }
            if let key = try? Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: pass) {
                return NIOSSHPrivateKey(custom: key)
            }
            throw KeyError.unsupported
        }
    }

    /// Parses the key into a summary, throwing `encrypted` rather than `unsupported` when a passphrase is missing.
    private static func describe(_ text: String, passphrase: String?) throws -> KeySummary {
        guard text.contains("OPENSSH PRIVATE KEY") else { throw KeyError.unreadable }
        let pass = passphrase.map { Data($0.utf8) }
        do {
            let key = try Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: pass)
            var blob = Data()
            blob.appendSSHString(Data("ssh-ed25519".utf8))
            blob.appendSSHString(key.publicKey.rawRepresentation)
            let fp = "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
            return KeySummary(kind: "ED25519", fingerprint: fp, publicKey: "ssh-ed25519 " + blob.base64EncodedString())
        } catch {
            if (try? Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: pass)) != nil {
                return KeySummary(kind: "RSA", fingerprint: "RSA key", publicKey: nil)
            }
            if passphrase == nil, text.count > 0 {
                if (try? Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: Data("x".utf8))) == nil,
                   isEncrypted(text) {
                    throw KeyError.encrypted
                }
            }
            throw KeyError.unsupported
        }
    }

    /// Reads the cipher name after the OpenSSH magic; "none" means no passphrase.
    private static func isEncrypted(_ text: String) -> Bool {
        let body = text.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        guard let data = Data(base64Encoded: body), data.count > 20 else { return false }
        let magic = "openssh-key-v1\0".utf8.count
        guard data.count > magic + 4 else { return false }
        let len = data[magic..<(magic + 4)].reduce(0) { ($0 << 8) | Int($1) }
        guard data.count >= magic + 4 + len else { return false }
        let cipher = String(decoding: data[(magic + 4)..<(magic + 4 + len)], as: UTF8.self)
        return cipher != "none"
    }

    private static func read(_ account: String) -> String? {
        SyncedKeychain.read(service: service, account: account)
    }

    private static func delete(_ account: String) {
        SyncedKeychain.delete(service: service, account: account)
    }
}

private extension Data {
    mutating func appendSSHString(_ bytes: Data) {
        var len = UInt32(bytes.count).bigEndian
        append(Data(bytes: &len, count: 4))
        append(bytes)
    }
}

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// The JSON Web Token Apple takes in place of a certificate: ES256, signed with the APNs key.
public enum ProviderToken {
    /// Kept this long, since Apple refuses a new one more often than every 20 minutes and an
    /// hour-old one expires.
    public static let lifetime: Double = 2400

    public enum Failure: Error { case badKey, unsupported }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The header and claims, before the signature: `{"alg":"ES256","kid":…}.{"iat":…,"iss":…}`.
    public static func unsigned(keyID: String, teamID: String, issuedAt: Int) -> String {
        func json(_ object: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        }
        return base64URL(json(["alg": "ES256", "kid": keyID])) + "." + base64URL(json(["iss": teamID, "iat": issuedAt]))
    }

    /// Signs with the key's PEM text (the .p8 file Apple gives). The key never leaves this function.
    public static func make(keyPEM: String, keyID: String, teamID: String, issuedAt: Int) throws -> String {
        let head = unsigned(keyID: keyID, teamID: teamID, issuedAt: issuedAt)
        #if canImport(CryptoKit)
        guard let key = try? P256.Signing.PrivateKey(pemRepresentation: keyPEM) else { throw Failure.badKey }
        // CryptoKit signs as raw r and s, 32 bytes each, which is what a JWT wants.
        let signature = try key.signature(for: Data(head.utf8)).rawRepresentation
        return head + "." + base64URL(signature)
        #else
        throw Failure.unsupported
        #endif
    }

    /// The cache file's form: when it was made, then the token.
    public static func cached(_ text: String, now: Double) -> String? {
        let parts = text.split(whereSeparator: { $0.isWhitespace })
        guard parts.count >= 2, let made = Double(parts[0]), now - made < lifetime, now >= made - 60 else { return nil }
        return String(parts[1])
    }
}

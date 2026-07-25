import Foundation
import CryptoKit

/// PKCE (RFC 7636) parameters for the Google sign-in flow, plus a CSRF `state`.
/// Mirrors the SketchUp `Cloud::Pkce` module exactly (same method `"s256"`, same
/// base64url-no-padding challenge) so both clients talk the identical `/v1/auth/google`
/// contract. The `verifier` never leaves the device; only the `challenge` travels.
public struct CloudPKCE: Equatable {
    public let verifier: String
    public let challenge: String
    public let method: String   // "s256" (lowercase, matching the backend)
    public let state: String

    public static func generate() -> CloudPKCE {
        let verifier = base64URL(randomBytes(64))
        return CloudPKCE(verifier: verifier, challenge: challenge(for: verifier),
                         method: "s256", state: base64URL(randomBytes(24)))
    }

    /// `base64url(SHA256(verifier))` without padding (RFC 7636 S256). Exposed for tests.
    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    /// base64url without padding (RFC 7636).
    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

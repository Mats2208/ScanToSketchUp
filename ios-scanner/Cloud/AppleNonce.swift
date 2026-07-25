import Foundation
import CryptoKit

/// Nonce for Sign in with Apple. `raw` is a random string sent (in the clear) to our
/// backend; `hashed` (its SHA-256 hex) goes into `ASAuthorizationAppleIDRequest.nonce`,
/// so it lands inside the signed identityToken. GoTrue re-hashes `raw` and compares —
/// binding the token to this request and preventing replay.
struct AppleNonce {
    let raw: String
    var hashed: String {
        SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func generate(length: Int = 32) -> AppleNonce {
        let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        while result.count < length {
            var bytes = [UInt8](repeating: 0, count: 16)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            for b in bytes where result.count < length && b < UInt8(charset.count) {
                result.append(charset[Int(b)])
            }
        }
        return AppleNonce(raw: result)
    }
}

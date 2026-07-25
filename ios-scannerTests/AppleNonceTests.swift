import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Apple Sign-in nonce")
struct AppleNonceTests {

    /// `hashed` is the SHA-256 hex of `raw` — the exact value that goes into
    /// `ASAuthorizationAppleIDRequest.nonce` and that GoTrue re-derives from the plaintext
    /// nonce we POST. NIST test vector SHA256("abc").
    @Test func hashedMatchesSHA256Vector() {
        let n = AppleNonce(raw: "abc")
        #expect(n.hashed == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func generateHasRequestedLengthAndHexHash() {
        let n = AppleNonce.generate(length: 32)
        #expect(n.raw.count == 32)
        #expect(n.hashed.count == 64)   // 32-byte digest, hex
        #expect(n.hashed.allSatisfy { $0.isHexDigit })
    }
}

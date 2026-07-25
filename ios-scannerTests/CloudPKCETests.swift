import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Cloud PKCE")
struct CloudPKCETests {

    /// RFC 7636 Appendix B test vector — proves base64url(SHA256(verifier)) matches
    /// exactly what the backend (and the SketchUp Ruby client) compute. Interop-critical.
    @Test func challengeMatchesRFC7636Vector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expected = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        #expect(CloudPKCE.challenge(for: verifier) == expected)
    }

    @Test func generatedParamsAreWellFormed() {
        let p = CloudPKCE.generate()
        #expect(p.method == "s256")
        #expect(p.verifier.count >= 43 && p.verifier.count <= 128)   // RFC length bounds
        #expect(!p.state.isEmpty)
        // base64url: no padding, no '+' or '/'.
        for s in [p.verifier, p.challenge, p.state] {
            #expect(!s.contains("="))
            #expect(!s.contains("+"))
            #expect(!s.contains("/"))
        }
        // Two generations differ (randomness).
        #expect(CloudPKCE.generate().verifier != p.verifier)
    }
}

import Testing
import Foundation
@testable import ScanToSketchUp

/// This project ships no shared backend: every deployment configures its own, and a
/// build with none is in *local mode* — scanning, measuring and exporting still work.
/// These tests pin down that resolution, because getting it wrong in either direction
/// is bad: a false positive sends requests to a URL that doesn't exist, and a false
/// negative hides the cloud from someone who did configure it.
@Suite("Cloud configuration")
struct CloudConfigTests {

    // MARK: - Resolution order

    @Test func environmentWinsOverInfoPlist() {
        // The env var is the documented dev override for the local mock; it has to
        // beat whatever the build baked in.
        let url = CloudConfig.resolveBaseURL(
            environment: "http://127.0.0.1:8787",
            infoPlist: "https://example.supabase.co/functions/v1/api")
        #expect(url?.absoluteString == "http://127.0.0.1:8787")
    }

    @Test func infoPlistUsedWhenNoEnvironmentOverride() {
        let url = CloudConfig.resolveBaseURL(
            environment: nil,
            infoPlist: "https://example.supabase.co/functions/v1/api")
        #expect(url?.absoluteString == "https://example.supabase.co/functions/v1/api")
    }

    @Test func neitherConfiguredMeansLocalMode() {
        #expect(CloudConfig.resolveBaseURL(environment: nil, infoPlist: nil) == nil)
    }

    @Test func emptyValuesFallThroughInsteadOfResolving() {
        // An empty env var must not shadow a perfectly good Info.plist value.
        let url = CloudConfig.resolveBaseURL(
            environment: "", infoPlist: "https://example.supabase.co/functions/v1/api")
        #expect(url?.absoluteString == "https://example.supabase.co/functions/v1/api")
        #expect(CloudConfig.resolveBaseURL(environment: "   ", infoPlist: "") == nil)
    }

    // MARK: - Normalisation

    @Test func trailingSlashesAreTrimmed() {
        // Routes are built as `<base>/v1/...`; a trailing slash would double up.
        #expect(CloudConfig.normalized("https://x.supabase.co/functions/v1/api/")?.absoluteString
                == "https://x.supabase.co/functions/v1/api")
        #expect(CloudConfig.normalized("https://x.supabase.co/functions/v1/api///")?.absoluteString
                == "https://x.supabase.co/functions/v1/api")
    }

    @Test func surroundingWhitespaceIsIgnored() {
        #expect(CloudConfig.normalized("  https://x.supabase.co/api \n")?.absoluteString
                == "https://x.supabase.co/api")
    }

    /// If the xcconfig variable was never substituted, xcodegen leaves the literal
    /// `$(SCAN_CLOUD_BASE_URL)` in Info.plist. Treating that as a URL would produce a
    /// build that tries to reach a host by that name; local mode is the honest answer.
    @Test func unsubstitutedBuildVariableIsRejected() {
        #expect(CloudConfig.normalized("$(SCAN_CLOUD_BASE_URL)") == nil)
        #expect(CloudConfig.resolveBaseURL(environment: nil, infoPlist: "$(SCAN_CLOUD_BASE_URL)") == nil)
    }

    @Test func garbageIsRejectedRatherThanHalfAccepted() {
        #expect(CloudConfig.normalized("not a url") == nil)
        #expect(CloudConfig.normalized("/functions/v1/api") == nil)   // no scheme
        #expect(CloudConfig.normalized("https://") == nil)            // no host
    }

    @Test func plainHTTPIsAllowedForTheLocalMock() {
        // ATS permits local networking only; the mock server is the reason.
        #expect(CloudConfig.normalized("http://127.0.0.1:8787")?.host == "127.0.0.1")
    }

    // MARK: - Regressions found in review

    /// A PRESENT but malformed env override must NOT fall through to the baked-in
    /// backend. A developer who thinks they are pointed at the local mock would
    /// otherwise upload test scans to the real server with no signal anywhere.
    @Test func malformedEnvironmentOverrideDoesNotFallBackToTheBakedInBackend() {
        let production = "https://example.supabase.co/functions/v1/api"
        #expect(CloudConfig.resolveBaseURL(environment: "localhost:8787", infoPlist: production) == nil)
        #expect(CloudConfig.resolveBaseURL(environment: "not a url", infoPlist: production) == nil)
        // ...but a blank override is "unset", not "malformed", and does fall through.
        #expect(CloudConfig.resolveBaseURL(environment: "  ", infoPlist: production)?.absoluteString == production)
    }

    /// `https://$(SCAN_HOST)/api` parses as a valid URL — parentheses are legal in a
    /// host — so a prefix-only check would let a half-configured build through and
    /// fail on every request with an opaque DNS error.
    @Test func buildVariablesAreRejectedAnywhereInTheString() {
        #expect(CloudConfig.containsBuildVariable("https://$(SCAN_HOST)/api"))
        #expect(CloudConfig.containsBuildVariable("https://${SCAN_HOST}/api"))
        #expect(CloudConfig.normalized("https://$(SCAN_HOST)/api") == nil)
        #expect(CloudConfig.normalized("${SCAN_CLOUD_BASE_URL}") == nil)
        #expect(!CloudConfig.containsBuildVariable("https://real.example.com/api"))
    }
}

@Suite("OAuth callback scheme")
struct CloudCallbackSchemeTests {

    private let oauth: [String: Any] = [
        "CFBundleURLName": "com.example.app.auth",
        "CFBundleURLSchemes": ["comexampleapp"],
    ]
    private let deepLink: [String: Any] = [
        "CFBundleURLName": "com.example.app.deeplink",
        "CFBundleURLSchemes": ["exampledeeplink"],
    ]

    /// An app may register several schemes. Taking the first one found would silently
    /// hand the OAuth flow a scheme iOS will never route the callback to.
    @Test func prefersTheUrlTypeNamedForAuth() {
        let scheme = CloudConfig.resolveCallbackScheme(
            urlTypes: [deepLink, oauth], preferredName: "com.example.app.auth")
        #expect(scheme == "comexampleapp")
    }

    @Test func fallsBackToTheFirstUsableSchemeWhenNothingMatches() {
        let scheme = CloudConfig.resolveCallbackScheme(
            urlTypes: [deepLink], preferredName: "com.example.app.auth")
        #expect(scheme == "exampledeeplink")
    }

    /// Guessing a scheme leaves the auth sheet waiting on a callback that can never
    /// arrive. `nil` lets the UI hide the button instead.
    @Test func returnsNilRatherThanGuessing() {
        #expect(CloudConfig.resolveCallbackScheme(urlTypes: nil, preferredName: nil) == nil)
        #expect(CloudConfig.resolveCallbackScheme(urlTypes: [], preferredName: nil) == nil)
        #expect(CloudConfig.resolveCallbackScheme(
            urlTypes: [["CFBundleURLSchemes": [String]()]], preferredName: nil) == nil)
    }

    @Test func rejectsUnsubstitutedSchemes() {
        let broken: [String: Any] = ["CFBundleURLSchemes": ["$(SCAN_URL_SCHEME)", "${SCAN_URL_SCHEME}"]]
        #expect(CloudConfig.resolveCallbackScheme(urlTypes: [broken], preferredName: nil) == nil)
    }
}

@Suite("Cloud service without a backend")
@MainActor
struct CloudServiceLocalModeTests {

    @Test func reportsNotConfigured() {
        let service = CloudService(baseURL: nil)
        #expect(service.isCloudConfigured == false)
        #expect(service.baseURL == nil)
    }

    /// A stored session must not be restored when there is nothing to use it against —
    /// otherwise the UI shows "signed in" while every request fails.
    @Test func doesNotAppearSignedIn() {
        let service = CloudService(baseURL: nil)
        #expect(service.isSignedIn == false)
        #expect(service.userEmail == nil)
    }

    /// The transport layer must refuse rather than attempt a request. This is the
    /// guarantee that replaced the old placeholder-URL behaviour.
    @Test func networkCallsFailFastWithNotConfigured() async {
        let service = CloudService(baseURL: nil)
        await #expect(throws: CloudError.notConfigured) {
            try await service.listScans()
        }
    }

    @Test func configuringABackendFlipsTheFlag() {
        let service = CloudService(baseURL: nil)
        #expect(service.isCloudConfigured == false)
        service.setBaseURL(URL(string: "http://127.0.0.1:8787")!)
        #expect(service.isCloudConfigured)
        #expect(service.baseURL?.absoluteString == "http://127.0.0.1:8787")
        service.setBaseURL(nil)          // back to local mode
        #expect(service.isCloudConfigured == false)
    }

    @Test func notConfiguredHasAUserFacingMessage() {
        // Surfaced in the UI, so it must not be an empty string or a raw code.
        #expect(CloudError.notConfigured.code == "not_configured")
        #expect(CloudError.notConfigured.userMessage.contains("servidor"))
        #expect(CloudError.notConfigured.errorDescription?.isEmpty == false)
    }
}

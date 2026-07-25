import Foundation
import Observation

/// App-level cloud session + upload orchestration. Holds the current `CloudSession`
/// (restored from the Keychain on launch), logs in/out, and uploads a built
/// `.scanpkg` via `POST /v1/upload`, refreshing the token ahead of expiry. Observable
/// so views react to sign-in state.
@MainActor
@Observable
public final class CloudService {
    public private(set) var session: CloudSession?

    /// The operator's backend, or `nil` when this build has none — see `CloudConfig`.
    /// `nil` is a supported state, not an error: scanning, measuring and exporting a
    /// `.scanpkg` all work without it.
    public private(set) var baseURL: URL?

    private var client: CloudAPIClient?
    private let webAuth = WebAuthenticator()

    /// True when a backend is configured. Views branch on this to show the local-mode
    /// state instead of a sign-in form that could not possibly succeed.
    public var isCloudConfigured: Bool { client != nil }

    /// Custom URL scheme the Google callback redirects to. Derived from the scheme this
    /// build actually registers in `CFBundleURLTypes` (see `CloudConfig.callbackScheme`),
    /// which `project.yml` sets per deployment. Must also be allow-listed in Supabase →
    /// Authentication → URL Configuration → Redirect URLs.
    private var googleRedirectURI: String? {
        CloudConfig.callbackScheme.map { "\($0)://auth" }
    }

    /// Google SSO needs a URL scheme this build actually registers, so iOS can deliver
    /// the callback. Guessing one would leave the auth sheet hanging forever on a
    /// callback that can never arrive — better to hide the button.
    public var isGoogleSignInAvailable: Bool {
        isCloudConfigured && CloudConfig.callbackScheme != nil
    }

    public init(baseURL: URL? = CloudConfig.configuredBaseURL) {
        self.baseURL = baseURL
        self.client = baseURL.map { CloudAPIClient(baseURL: $0) }
        self.session = Self.restoreSession(for: baseURL)
    }

    /// Restores a stored session only when it belongs to *this* backend.
    ///
    /// Tokens are issued by one deployment and meaningless to another, so a session
    /// is remembered together with the base URL that produced it. Without this, moving
    /// a build between backends (or dropping to local mode and back) leaves the app
    /// showing "signed in" with the previous account's e-mail while every request 401s.
    /// A mismatch — or local mode — clears the Keychain rather than leaving credentials
    /// lying around unusable.
    private static func restoreSession(for baseURL: URL?) -> CloudSession? {
        guard let baseURL else {
            CloudSessionStore.clear()
            return nil
        }
        guard let stored = CloudSessionStore.load() else { return nil }
        guard CloudSessionStore.loadBaseURL() == baseURL.absoluteString else {
            CloudSessionStore.clear()
            return nil
        }
        return stored
    }

    /// The API client, or `CloudError.notConfigured` when this build has no backend.
    /// Every network path goes through here, so an unconfigured build can never issue
    /// a request against a URL that does not exist.
    private func api() throws -> CloudAPIClient {
        guard let client else { throw CloudError.notConfigured }
        return client
    }

    public var isSignedIn: Bool { session != nil }
    public var userEmail: String? { session?.user.email }

    // MARK: - Library cache (survives tab switches, so the Nube tab doesn't reload
    // from scratch every time you enter it).
    public private(set) var cachedScans: [CloudScan] = []
    public private(set) var cachedFolders: [CloudFolder] = []
    public private(set) var libraryLoaded = false
    private var lastLibraryLoad: Date?
    /// How long a cached library is considered fresh before a silent background refresh.
    private let libraryTTL: TimeInterval = 60

    /// Full fetch of scans + folders into the cache.
    @discardableResult
    public func refreshLibrary() async throws -> (scans: [CloudScan], folders: [CloudFolder]) {
        async let scansTask = listScans()
        async let foldersTask = listFolders()
        let (scans, folders) = try await (scansTask, foldersTask)
        cachedScans = scans
        cachedFolders = folders
        libraryLoaded = true
        lastLibraryLoad = Date()
        return (scans, folders)
    }

    /// Fetch only if the cache is empty or stale; otherwise a no-op (instant).
    public func loadLibraryIfNeeded() async throws {
        if libraryLoaded, let t = lastLibraryLoad,
           Date().timeIntervalSince(t) < libraryTTL { return }
        try await refreshLibrary()
    }

    private func clearLibraryCache() {
        cachedScans = []
        cachedFolders = []
        libraryLoaded = false
        lastLibraryLoad = nil
    }

    public func login(email: String, password: String) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = try await api().login(email: trimmed, password: password)
        session = s
        CloudSessionStore.save(s, baseURL: baseURL)
    }

    /// Google SSO via the system web-auth sheet, reusing the backend's
    /// `/v1/auth/google/*` endpoints (no Google SDK). Throws `CloudError` code
    /// `"cancelled"` if the user dismisses the sheet.
    public func signInWithGoogle() async throws {
        guard let scheme = CloudConfig.callbackScheme, let redirectURI = googleRedirectURI else {
            throw CloudError(
                code: "no_callback_scheme",
                message: "Esta compilación no registra un esquema de URL para el retorno de Google.",
                httpStatus: nil)
        }
        let pkce = CloudPKCE.generate()
        let authURL = try await api().googleStart(
            redirectURI: redirectURI, codeChallenge: pkce.challenge, state: pkce.state)
        let callback = try await webAuth.authenticate(url: authURL, callbackScheme: scheme)

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
        guard let code = items?.first(where: { $0.name == "code" })?.value,
              let state = items?.first(where: { $0.name == "state" })?.value,
              state == pkce.state else {
            throw CloudError(code: "bad_request",
                             message: "Respuesta de Google inválida (state no coincide).", httpStatus: nil)
        }
        let s = try await api().googleToken(
            code: code, codeVerifier: pkce.verifier, redirectURI: redirectURI)
        session = s
        CloudSessionStore.save(s, baseURL: baseURL)
    }

    /// Sign in with Apple: exchange the `identityToken` from `ASAuthorization` for a
    /// session (`POST /v1/auth/apple`). `nonce` is the plaintext nonce whose SHA-256 was
    /// passed to the `ASAuthorizationAppleIDRequest`; `fullName` only on first login.
    public func signInWithApple(identityToken: String, nonce: String?,
                                fullName: String?) async throws {
        let s = try await api().appleSignIn(
            identityToken: identityToken, nonce: nonce, fullName: fullName)
        session = s
        CloudSessionStore.save(s, baseURL: baseURL)
    }

    public func logout() {
        refreshInFlight?.cancel()
        refreshInFlight = nil
        session = nil
        CloudSessionStore.clear()
        clearLibraryCache()
    }

    /// Delete the signed-in user's account server-side (`DELETE /v1/account`), then sign
    /// out locally (clears session, Keychain, and library cache). Throws `CloudError` on
    /// failure — the caller keeps the session so the user can retry.
    public func deleteAccount() async throws {
        let token = try await freshToken()
        try await api().deleteAccount(accessToken: token)
        logout()
    }

    /// Point the client at a different backend (e.g. the local mock), or pass `nil` to
    /// drop back to local mode. Signs out either way.
    public func setBaseURL(_ url: URL?) {
        baseURL = url
        client = url.map { CloudAPIClient(baseURL: $0) }
        logout()
    }

    /// Upload a built package. Retries once on `checksum_mismatch` (transient wire
    /// corruption). If `folderId` is non-nil, chains a `PATCH /v1/scans/:id` to file it into
    /// that folder (upload itself takes no `folderId`, per CLOUD_API.md §6). Throws
    /// `CloudError` (`unauthorized` when not signed in).
    @discardableResult
    public func upload(package: ScanPackageBuilder.Package,
                       manifest: Manifest, folderId: String? = nil) async throws -> CloudScan {
        let token = try await freshToken()
        let data = try Data(contentsOf: package.url)
        let meta = CloudAPIClient.UploadMetadata(
            scanId: manifest.scanId, projectName: manifest.projectName,
            sha256: package.sha256, formatVersion: manifest.formatVersion,
            status: manifest.status, createdAt: manifest.createdAt)
        let scan: CloudScan
        do {
            scan = try await api().upload(data: data, meta: meta, accessToken: token)
        } catch let e as CloudError where e.code == "checksum_mismatch" {
            scan = try await api().upload(data: data, meta: meta, accessToken: token)
        }
        guard let folderId else { return scan }
        return try await api().updateScan(id: scan.id, folderId: .some(folderId), accessToken: token)
    }

    /// The signed-in user's uploaded scans (`GET /v1/scans`). Throws if not signed in.
    public func listScans() async throws -> [CloudScan] {
        let token = try await freshToken()
        return try await api().listScans(accessToken: token)
    }

    /// Download a scan's `.scanpkg` bytes (`GET /v1/scans/:id/download`) — the way a
    /// cloud-only scan comes back to the device to be reviewed/exported again.
    public func downloadScan(id: String) async throws -> Data {
        let token = try await freshToken()
        return try await api().downloadScan(id: id, accessToken: token)
    }

    /// Delete a cloud scan (`DELETE /v1/scans/:id`).
    public func deleteScan(id: String) async throws {
        let token = try await freshToken()
        try await api().deleteScan(id: id, accessToken: token)
    }

    /// Rename a cloud scan (`PATCH /v1/scans/:id`) → the updated scan.
    @discardableResult
    public func renameScan(id: String, to name: String) async throws -> CloudScan {
        let token = try await freshToken()
        return try await api().renameScan(id: id, projectName: name, accessToken: token)
    }

    /// Move a scan into a folder, or unfile it when `folderId` is nil (`PATCH /v1/scans/:id`).
    @discardableResult
    public func moveScan(id: String, toFolder folderId: String?) async throws -> CloudScan {
        let token = try await freshToken()
        return try await api().updateScan(id: id, folderId: .some(folderId), accessToken: token)
    }

    /// Move several scans at once into a folder, or unfile them (`PATCH /v1/scans`, CP-0003).
    /// Returns how many scans were updated; the server is all-or-nothing (throws if any id
    /// doesn't resolve, none get moved).
    @discardableResult
    public func moveScans(ids: [String], toFolder folderId: String?) async throws -> Int {
        let token = try await freshToken()
        return try await api().moveScans(ids: ids, folderId: folderId, accessToken: token)
    }

    // MARK: - Folders

    /// The signed-in user's folders (`GET /v1/folders`, ordered by `position`).
    public func listFolders() async throws -> [CloudFolder] {
        let token = try await freshToken()
        return try await api().listFolders(accessToken: token)
    }

    /// Create a folder (`POST /v1/folders`) → the new folder. `parentId` nests it under an
    /// existing folder (CP-0003); `nil` (default) creates it at the root.
    @discardableResult
    public func createFolder(name: String, parentId: String? = nil) async throws -> CloudFolder {
        let token = try await freshToken()
        return try await api().createFolder(name: name, parentId: parentId, accessToken: token)
    }

    /// Rename a folder (`PATCH /v1/folders/:id`) → the updated folder.
    @discardableResult
    public func renameFolder(id: String, to name: String) async throws -> CloudFolder {
        let token = try await freshToken()
        return try await api().renameFolder(id: id, name: name, accessToken: token)
    }

    /// Reorder a folder among its siblings (`PATCH /v1/folders/:id { position }`, CP-0003).
    @discardableResult
    public func reorderFolder(id: String, position: Double) async throws -> CloudFolder {
        let token = try await freshToken()
        return try await api().updateFolder(id: id, position: position, accessToken: token)
    }

    /// Move a folder under a new parent, or promote it to root when `parentId` is `nil`
    /// (`PATCH /v1/folders/:id { parentId }`, CP-0003). The server rejects cycles (`400`).
    @discardableResult
    public func moveFolder(id: String, toParent parentId: String?) async throws -> CloudFolder {
        let token = try await freshToken()
        return try await api().updateFolder(id: id, parentId: .some(parentId), accessToken: token)
    }

    /// Delete a folder (`DELETE /v1/folders/:id`). Scans inside are unfiled, sub-folders are
    /// promoted to root — neither is deleted.
    public func deleteFolder(id: String) async throws {
        let token = try await freshToken()
        try await api().deleteFolder(id: id, accessToken: token)
    }

    /// A valid access token, refreshing if it's near expiry. Throws if not signed in.
    /// In-flight token refresh, shared by concurrent callers.
    ///
    /// `refreshLibrary()` fires `listScans()` and `listFolders()` with `async let`, and
    /// both call `freshToken()`. Without coalescing, the first suspends on the network
    /// and the second reads the same not-yet-rotated session and spends the refresh
    /// token a second time — which GoTrue rejects with `invalid_grant` once the reuse
    /// window closes, surfacing as a spurious "Sesión vencida" on an ordinary refresh.
    private var refreshInFlight: Task<String, Error>?

    private func freshToken() async throws -> String {
        // Order matters: "no backend configured" is more fundamental than "not signed
        // in", and reporting the latter would send the user to a login screen that
        // could not possibly work.
        guard client != nil else { throw CloudError.notConfigured }
        guard let s = session else {
            throw CloudError(code: "unauthorized",
                             message: "No hay sesión. Iniciá sesión primero.", httpStatus: nil)
        }
        guard s.isExpiring() else { return s.accessToken }

        // Another caller is already refreshing: wait for its result instead of
        // starting a second exchange.
        if let refreshInFlight { return try await refreshInFlight.value }

        let task = Task { [refreshToken = s.refreshToken] () async throws -> String in
            let refreshed = try await self.api().refresh(refreshToken: refreshToken)
            self.session = refreshed
            CloudSessionStore.save(refreshed, baseURL: self.baseURL)
            return refreshed.accessToken
        }
        refreshInFlight = task
        defer { refreshInFlight = nil }
        return try await task.value
    }
}

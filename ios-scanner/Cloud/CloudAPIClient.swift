import Foundation

/// Async client for the `/v1` cloud API (CLOUD_API.md). Mirrors the SketchUp Ruby
/// client for interop: routes are `<baseURL>/v1/...`, auth is `Authorization: Bearer`,
/// and non-2xx bodies carry a `{error:{code,message}}` envelope. No `apikey` header —
/// the edge function is public (Windows verified this end-to-end).
public struct CloudAPIClient {

    public struct UploadMetadata {
        public var scanId: String
        public var projectName: String
        public var sha256: String
        public var formatVersion: String
        public var status: String
        public var createdAt: String
    }

    private let baseString: String
    private let session: URLSession

    /// - Parameter baseURL: the operator's backend. No default on purpose: this
    ///   project ships no shared server, so there is no sensible one. Callers get it
    ///   from `CloudConfig.configuredBaseURL` and handle `nil` (local mode).
    public init(baseURL: URL, session: URLSession = .shared) {
        // Trim trailing slashes so `<base>/v1/...` never doubles up (matches Ruby client).
        var s = baseURL.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        self.baseString = s
        self.session = session
    }

    // MARK: - Auth

    public func login(email: String, password: String) async throws -> CloudSession {
        try await postJSON("/v1/auth/login", body: ["email": email, "password": password])
    }

    public func refresh(refreshToken: String) async throws -> CloudSession {
        try await postJSON("/v1/auth/refresh", body: ["refreshToken": refreshToken])
    }

    /// `POST /v1/auth/apple` (CLOUD_API.md §3) — exchanges the Apple `identityToken` (JWT)
    /// for a session. `nonce` is the plaintext nonce (its SHA-256 is inside the token;
    /// GoTrue validates it); `fullName` only arrives on first login. Both optional.
    public func appleSignIn(identityToken: String, nonce: String?,
                            fullName: String?) async throws -> CloudSession {
        var body = ["identityToken": identityToken]
        if let nonce { body["nonce"] = nonce }
        if let fullName { body["fullName"] = fullName }
        return try await postJSON("/v1/auth/apple", body: body)
    }

    /// `DELETE /v1/account` (CLOUD_API.md §3) — the token's owner deletes itself, all or
    /// nothing (App Store 5.1.1(v)). Empty body → 204.
    public func deleteAccount(accessToken: String) async throws {
        let req = request("/v1/account", method: "DELETE", token: accessToken)
        let (data, resp) = try await session.data(for: req)
        try ensureOK(data, resp)   // 204, no body to decode
    }

    // MARK: - Google SSO (reuses the desktop `/v1/auth/google/*` endpoints; see CLOUD_API.md §3)

    /// `GET /v1/auth/google/start` → the provider authorization URL to open in a
    /// web-auth session. Query params match the SketchUp client (`code_challenge_method=s256`).
    public func googleStart(redirectURI: String, codeChallenge: String,
                            state: String) async throws -> URL {
        var comps = URLComponents(string: baseString + "/v1/auth/google/start")!
        comps.queryItems = [
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
            URLQueryItem(name: "state", value: state),
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await session.data(for: req)
        let wrap: AuthURLWrapper = try decode(data, resp)
        guard let url = URL(string: wrap.authorizationUrl) else {
            throw CloudError(code: "bad_request", message: "URL de autorización inválida.", httpStatus: nil)
        }
        return url
    }

    /// `POST /v1/auth/google/token` → session. Body `{ code, codeVerifier, redirectUri }`
    /// (the backend ignores `redirectUri`; sent for parity with the Ruby client).
    public func googleToken(code: String, codeVerifier: String,
                            redirectURI: String) async throws -> CloudSession {
        try await postJSON("/v1/auth/google/token",
                           body: ["code": code, "codeVerifier": codeVerifier, "redirectUri": redirectURI])
    }

    // MARK: - Scans

    /// `GET /v1/scans` → the signed-in user's uploaded scans (owner-scoped).
    public func listScans(accessToken: String) async throws -> [CloudScan] {
        var req = request("/v1/scans", method: "GET", token: accessToken)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await session.data(for: req)
        let wrap: ScansWrapper = try decode(data, resp)
        return wrap.scans
    }

    /// `GET /v1/scans/:id/download` → the raw `.scanpkg` bytes (CLOUD_API.md §5).
    /// The real backend streams the bytes; the contract also allows a `302` to a
    /// signed Storage URL, which URLSession follows transparently.
    public func downloadScan(id: String, accessToken: String) async throws -> Data {
        var req = request("/v1/scans/\(id)/download", method: "GET", token: accessToken)
        req.setValue("application/zip", forHTTPHeaderField: "Accept")
        let (data, resp) = try await session.data(for: req)
        try ensureOK(data, resp)
        return data
    }

    /// `DELETE /v1/scans/:id` → 204 (also removes the object in Storage).
    public func deleteScan(id: String, accessToken: String) async throws {
        let req = request("/v1/scans/\(id)", method: "DELETE", token: accessToken)
        let (data, resp) = try await session.data(for: req)
        try ensureOK(data, resp)   // 204, no body to decode
    }

    /// `PATCH /v1/scans/:id` with `{ projectName }` → the updated scan.
    public func renameScan(id: String, projectName: String,
                           accessToken: String) async throws -> CloudScan {
        try await updateScan(id: id, projectName: projectName, accessToken: accessToken)
    }

    /// `PATCH /v1/scans/:id` — rename and/or move (CLOUD_API.md §5). At least one field must be
    /// provided. `folderId` is a distinguished 3-state: omit to leave unchanged, pass `.some(id)`
    /// to move, pass `.some(nil)` to unfile (sent as JSON `null` via `NSNull`).
    public func updateScan(id: String, projectName: String? = nil,
                           folderId: String?? = .none,
                           accessToken: String) async throws -> CloudScan {
        let body = Self.scanUpdateBody(projectName: projectName, folderId: folderId)
        var req = request("/v1/scans/\(id)", method: "PATCH", token: accessToken)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        let wrap: ScanWrapper = try decode(data, resp)
        return wrap.scan
    }

    /// Builds the `PATCH /v1/scans/:id` JSON body. `folderId` is 3-state: `.none` omits the
    /// key (leave unchanged), `.some(id)` sets it, `.some(nil)` emits JSON `null` (unfile).
    /// Extracted for unit testing the contract's "at least one field, present-key" semantics.
    static func scanUpdateBody(projectName: String?, folderId: String??) -> [String: Any] {
        var body: [String: Any] = [:]
        if let projectName { body["projectName"] = projectName }
        if case let .some(value) = folderId { body["folderId"] = value ?? NSNull() }
        return body
    }

    // MARK: - Folders (CLOUD_API.md §8, CP-0003)

    /// `GET /v1/folders` → the signed-in user's folders (owner-scoped, ordered by
    /// `position` ascending — CP-0003 breaking change, was `name`). Flat list; the tree
    /// (via `parentId`) is built client-side.
    public func listFolders(accessToken: String) async throws -> [CloudFolder] {
        var req = request("/v1/folders", method: "GET", token: accessToken)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await session.data(for: req)
        let wrap: FoldersWrapper = try decode(data, resp)
        return wrap.folders
    }

    /// `POST /v1/folders` with `{ name, position?, parentId? }` → `201 { folder }`. Omitting
    /// `position`/`parentId` and passing them as `nil` are equivalent here (both default to
    /// end-of-list / root on the server), so plain optionals are enough — unlike the 3-state
    /// `parentId` on `updateFolder`, where "omit" and "explicit null" mean different things.
    public func createFolder(name: String, position: Double? = nil, parentId: String? = nil,
                             accessToken: String) async throws -> CloudFolder {
        var body: [String: Any] = ["name": name]
        if let position { body["position"] = position }
        if let parentId { body["parentId"] = parentId }
        var req = request("/v1/folders", method: "POST", token: accessToken)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        let wrap: FolderWrapper = try decode(data, resp)
        return wrap.folder
    }

    /// `PATCH /v1/folders/:id` — rename/reorder/reparent (CLOUD_API.md §8, CP-0003). At
    /// least one of `name`/`position`/`parentId` must be provided. `parentId` is a
    /// distinguished 3-state: omit to leave unchanged, `.some(id)` to reparent, `.some(nil)`
    /// to promote to root. The server rejects a `parentId` that would create a cycle (`400`).
    public func updateFolder(id: String, name: String? = nil, position: Double? = nil,
                             parentId: String?? = .none,
                             accessToken: String) async throws -> CloudFolder {
        let body = Self.folderUpdateBody(name: name, position: position, parentId: parentId)
        var req = request("/v1/folders/\(id)", method: "PATCH", token: accessToken)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        let wrap: FolderWrapper = try decode(data, resp)
        return wrap.folder
    }

    /// Builds the `PATCH /v1/folders/:id` JSON body. `parentId` is 3-state: `.none` omits
    /// the key (leave unchanged), `.some(id)` sets it, `.some(nil)` emits JSON `null`
    /// (promote to root). Extracted for unit testing, mirroring `scanUpdateBody`.
    static func folderUpdateBody(name: String?, position: Double?, parentId: String??) -> [String: Any] {
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        if let position { body["position"] = position }
        if case let .some(value) = parentId { body["parentId"] = value ?? NSNull() }
        return body
    }

    /// `PATCH /v1/folders/:id` with `{ name }` → the renamed folder. Convenience over `updateFolder`.
    public func renameFolder(id: String, name: String,
                             accessToken: String) async throws -> CloudFolder {
        try await updateFolder(id: id, name: name, accessToken: accessToken)
    }

    /// `DELETE /v1/folders/:id` → 204. Scans inside are unfiled, not deleted; sub-folders
    /// (`parentId` pointing here) are promoted to root, not deleted either.
    public func deleteFolder(id: String, accessToken: String) async throws {
        let req = request("/v1/folders/\(id)", method: "DELETE", token: accessToken)
        let (data, resp) = try await session.data(for: req)
        try ensureOK(data, resp)   // 204, no body to decode
    }

    /// `PATCH /v1/scans` (plural, CP-0003) — move several scans at once. `folderId` is
    /// always sent explicitly (even JSON `null` to unfile), same semantics as the singular
    /// endpoint. All-or-nothing on the server: if any `scanId`/`folderId` doesn't resolve to
    /// the caller's own rows, none are moved (`404`). Returns how many scans were updated.
    public func moveScans(ids: [String], folderId: String?,
                          accessToken: String) async throws -> Int {
        let body = Self.moveScansBody(scanIds: ids, folderId: folderId)
        var req = request("/v1/scans", method: "PATCH", token: accessToken)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        let wrap: MoveScansWrapper = try decode(data, resp)
        return wrap.updated
    }

    /// Builds the `PATCH /v1/scans` JSON body. Unlike the singular endpoint's `folderId`,
    /// this one is always present — there's no "leave unchanged" state for a batch move.
    static func moveScansBody(scanIds: [String], folderId: String?) -> [String: Any] {
        ["scanIds": scanIds, "folderId": folderId ?? NSNull()]
    }

    // MARK: - Upload

    public func upload(data: Data, meta: UploadMetadata,
                       accessToken: String) async throws -> CloudScan {
        var req = request("/v1/upload", method: "POST", token: accessToken)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue(meta.scanId, forHTTPHeaderField: "X-Scan-Id")
        req.setValue(meta.projectName, forHTTPHeaderField: "X-Project-Name")
        req.setValue(meta.sha256, forHTTPHeaderField: "X-Content-SHA256")
        req.setValue(meta.formatVersion, forHTTPHeaderField: "X-Format-Version")
        req.setValue(meta.status, forHTTPHeaderField: "X-Status")
        req.setValue(meta.createdAt, forHTTPHeaderField: "X-Created-At")

        let (respData, resp) = try await session.upload(for: req, from: data)
        let wrapper: ScanWrapper = try decode(respData, resp)
        return wrapper.scan
    }

    // MARK: - Plumbing

    private struct ScanWrapper: Codable { let scan: CloudScan }
    private struct ScansWrapper: Codable { let scans: [CloudScan] }
    private struct FolderWrapper: Codable { let folder: CloudFolder }
    private struct FoldersWrapper: Codable { let folders: [CloudFolder] }
    private struct MoveScansWrapper: Codable { let updated: Int }
    private struct AuthURLWrapper: Codable { let authorizationUrl: String }
    private struct ErrorEnvelope: Codable { struct Body: Codable { let code: String; let message: String }; let error: Body }

    private func request(_ path: String, method: String, token: String?) -> URLRequest {
        var r = URLRequest(url: URL(string: baseString + path)!)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return r
    }

    private func postJSON<T: Decodable>(_ path: String, body: [String: String],
                                        token: String? = nil) async throws -> T {
        var req = request(path, method: "POST", token: token)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        return try decode(data, resp)
    }

    private func ensureOK(_ data: Data, _ resp: URLResponse) throws {
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw apiError(data, status) }
    }

    private func decode<T: Decodable>(_ data: Data, _ resp: URLResponse) throws -> T {
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw apiError(data, status) }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw CloudError(code: "decode_error",
                             message: "Respuesta no reconocida del servidor.", httpStatus: status)
        }
    }

    private func apiError(_ data: Data, _ status: Int) -> CloudError {
        if let env = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            return CloudError(code: env.error.code, message: env.error.message, httpStatus: status)
        }
        return CloudError(code: "http_\(status)", message: "HTTP \(status)", httpStatus: status)
    }
}

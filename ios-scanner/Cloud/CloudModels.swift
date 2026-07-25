import Foundation

/// Cloud transport configuration. Routes hang off `<baseURL>/v1` (see CLOUD_API.md).
///
/// Nothing about any particular deployment is committed to this repository: the base
/// URL comes from `SCANCloudBaseURL` in Info.plist, which `project.yml` injects from
/// `SCAN_CLOUD_BASE_URL` in `Config/Local.xcconfig` (git-ignored). Set it up with
/// `python selfhost/panel.py`, or by hand from `Config/Local.example.xcconfig`.
///
/// When it is not set the app is in **local mode**: scanning, measuring and exporting
/// a `.scanpkg` all work with no account and no server.
///
/// Views must branch on `CloudService.isCloudConfigured`, NOT on `isConfigured` here:
/// this one is a `static let` resolved once at launch and does not reflect a later
/// `CloudService.setBaseURL(_:)`.
public enum CloudConfig {
    /// Operator-configured backend, or `nil` when the app is in local mode.
    ///
    /// Resolution order:
    ///   1. `SCAN_CLOUD_BASE_URL` in the environment — dev override for the local
    ///      mock (`http://127.0.0.1:8787`), set in the Xcode scheme. Never set in
    ///      a shipped build.
    ///   2. `SCANCloudBaseURL` from Info.plist — the operator's own backend.
    ///   3. `nil` — local mode.
    public static let configuredBaseURL: URL? = resolveBaseURL(
        environment: ProcessInfo.processInfo.environment["SCAN_CLOUD_BASE_URL"],
        infoPlist: Bundle.main.object(forInfoDictionaryKey: "SCANCloudBaseURL") as? String)

    /// Pure resolution, extracted so it can be tested without a bundle or a process
    /// environment. `configuredBaseURL` is just this applied to the real ones.
    ///
    /// A value that is empty, whitespace, still an unsubstituted `$(...)` placeholder,
    /// or not a valid absolute URL resolves to `nil` rather than to something broken:
    /// an unconfigured build must land in local mode, never in a half-configured one.
    static func resolveBaseURL(environment: String?, infoPlist: String?) -> URL? {
        // A PRESENT env override wins outright, even if it is malformed: falling back
        // to the baked-in backend would silently send a developer who thinks they are
        // pointed at the local mock straight to the real one. Present-but-invalid
        // resolves to nil (local mode), which is loud and safe.
        if let environment, !environment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return normalized(environment)
        }
        if let infoPlist { return normalized(infoPlist) }
        return nil
    }

    /// True when an operator has pointed this build at a backend.
    public static var isConfigured: Bool { configuredBaseURL != nil }

    /// Custom URL scheme this build registers, used as the OAuth callback for the
    /// Google web flow. Read from `CFBundleURLTypes` rather than hard-coded, because
    /// `project.yml` derives it per deployment from `SCAN_URL_SCHEME` — two builds of
    /// this app must not claim the same scheme.
    public static let callbackScheme: String? = resolveCallbackScheme(
        urlTypes: Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
        preferredName: (Bundle.main.bundleIdentifier).map { "\($0).auth" })

    /// Pure resolution, so it can be tested without a bundle.
    ///
    /// Prefers the URL type named `<bundle-id>.auth` — the one `project.yml` declares
    /// for OAuth — because an app may register several schemes (deep links, document
    /// types) and picking the first one found would silently break the callback.
    /// Falls back to the first usable scheme, and to `nil` if there is none.
    static func resolveCallbackScheme(urlTypes: [[String: Any]]?, preferredName: String?) -> String? {
        guard let urlTypes else { return nil }

        func usableScheme(_ type: [String: Any]) -> String? {
            guard let schemes = type["CFBundleURLSchemes"] as? [String] else { return nil }
            return schemes.first { !$0.isEmpty && !containsBuildVariable($0) }
        }

        if let preferredName,
           let match = urlTypes.first(where: { ($0["CFBundleURLName"] as? String) == preferredName }),
           let scheme = usableScheme(match) {
            return scheme
        }
        return urlTypes.lazy.compactMap(usableScheme).first
    }

    /// True when the string still contains an unsubstituted build setting, in either
    /// syntax Xcode accepts. Anywhere in the string, not just at the start: a value
    /// like `https://$(SCAN_HOST)/api` parses as a perfectly valid URL and would
    /// otherwise produce a build that looks configured and fails on every request.
    static func containsBuildVariable(_ value: String) -> Bool {
        value.contains("$(") || value.contains("${")
    }

    /// Trims whitespace and any trailing slashes, and rejects empty/invalid input.
    static func normalized(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty, !containsBuildVariable(trimmed) else { return nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme,
              !scheme.isEmpty, url.host != nil else { return nil }
        return url
    }
}

public struct CloudUser: Codable, Equatable {
    public var id: String
    public var email: String
}

/// Auth session returned by every `/v1/auth/*` endpoint. Tokens are opaque; the client
/// never parses them, only checks `expiresAt` to refresh ahead of expiry.
public struct CloudSession: Codable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var tokenType: String
    public var expiresAt: String   // ISO-8601
    public var user: CloudUser

    public var expiryDate: Date? { CloudDate.parse(expiresAt) }

    /// True when the access token is within `buffer` seconds of expiring (clock-skew safe).
    public func isExpiring(buffer: TimeInterval = 60) -> Bool {
        guard let d = expiryDate else { return false }
        return d.timeIntervalSinceNow <= buffer
    }
}

/// Cloud scan metadata (CLOUD_API.md §4). Returned by upload/list/get.
public struct CloudScan: Codable, Equatable, Identifiable {
    public var id: String
    public var projectName: String
    public var createdAt: String
    public var updatedAt: String?
    public var sizeBytes: Int
    public var sha256: String
    public var status: String
    public var ownerId: String?
    public var storagePath: String?
    public var formatVersion: String?
    /// UUID of the folder this scan belongs to, or `nil` if unfiled (CLOUD_API.md §4/§8).
    public var folderId: String?
}

/// Cloud folder for grouping scans (CLOUD_API.md §8). Owner-scoped; deleting a folder
/// never deletes its scans — they fall back to `folderId: nil`. CP-0003 adds `position`
/// (fractional manual order), `parentId` (uuid|null — flat list, tree built client-side),
/// and `scanCount` (direct count, not recursive over sub-folders).
public struct CloudFolder: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var ownerId: String?
    public var createdAt: String?
    public var updatedAt: String?
    public var position: Double
    public var parentId: String?
    public var scanCount: Int

    public init(id: String, name: String, ownerId: String? = nil, createdAt: String? = nil,
               updatedAt: String? = nil, position: Double = 0, parentId: String? = nil,
               scanCount: Int = 0) {
        self.id = id; self.name = name; self.ownerId = ownerId
        self.createdAt = createdAt; self.updatedAt = updatedAt
        self.position = position; self.parentId = parentId; self.scanCount = scanCount
    }

    // Custom decode: `position`/`parentId`/`scanCount` default rather than fail when absent,
    // so fixtures/mocks from before CP-0003 still decode.
    private enum CodingKeys: String, CodingKey {
        case id, name, ownerId, createdAt, updatedAt, position, parentId, scanCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        ownerId = try c.decodeIfPresent(String.self, forKey: .ownerId)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0
        parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        scanCount = try c.decodeIfPresent(Int.self, forKey: .scanCount) ?? 0
    }
}

/// API error carrying the `{error:{code,message}}` envelope plus the HTTP status.
public struct CloudError: Error, LocalizedError, Equatable, Sendable {
    public var code: String
    public var message: String
    public var httpStatus: Int?

    public var errorDescription: String? { message.isEmpty ? code : message }

    /// No backend is configured in this build (`CloudConfig.isConfigured == false`).
    /// Callers should prefer checking `isConfigured` and presenting the local-mode
    /// state; this exists so the transport layer can never silently attempt a
    /// request against a URL that does not exist.
    public static let notConfigured = CloudError(
        code: "not_configured",
        message: "Esta compilación no tiene un servidor de nube configurado.",
        httpStatus: nil)

    /// Human-friendly Spanish message for common codes.
    public var userMessage: String {
        switch code {
        case "not_configured":
            return "Esta app no tiene un servidor configurado. Escanear, medir y exportar funcionan igual."
        case "invalid_credentials": return "Email o contraseña incorrectos."
        case "unauthorized", "token_expired": return "Sesión vencida. Iniciá sesión de nuevo."
        case "checksum_mismatch": return "Falló la verificación de integridad. Reintentá."
        case "payload_too_large": return "El paquete es demasiado grande para subir."
        default: return message.isEmpty ? "Error de red (\(code))." : message
        }
    }
}

enum CloudDate {
    static func parse(_ s: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: s)
    }
}

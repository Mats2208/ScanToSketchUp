import Foundation
import Security

/// Persists the cloud `CloudSession` in the Keychain — access/refresh tokens are
/// secrets and must not sit in UserDefaults. Short-lived tokens, refreshed on use.
enum CloudSessionStore {
    /// Keychain service, derived from the bundle so two builds of this app (yours
    /// and someone else's fork) never share or clobber each other's stored session.
    private static let service = (Bundle.main.bundleIdentifier ?? "app.scantosketchup") + ".cloud"
    private static let account = "session"
    /// The backend that issued the stored session. Tokens are meaningless to a
    /// different deployment, so the session is only restored when this matches.
    private static let baseURLAccount = "session.baseURL"

    // MARK: - Session

    /// `baseURL` has no default on purpose: a session stored without the backend that
    /// issued it is indistinguishable from one issued by a different deployment, and
    /// `CloudService.restoreSession` would discard it. Making it required means the
    /// compiler catches a caller that forgets, instead of the user silently losing a
    /// session on next launch.
    static func save(_ session: CloudSession, baseURL: URL?) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        write(data, account: account)
        if let baseURL, let urlData = baseURL.absoluteString.data(using: .utf8) {
            write(urlData, account: baseURLAccount)
        } else {
            // No backend to attribute this session to: drop any previous marker rather
            // than leaving one that points at a deployment this session did not come from.
            delete(account: baseURLAccount)
        }
    }

    static func load() -> CloudSession? {
        guard let data = read(account: account) else { return nil }
        return try? JSONDecoder().decode(CloudSession.self, from: data)
    }

    /// Absolute string of the backend the stored session belongs to, or nil when the
    /// session predates this being recorded (treated as a mismatch, so it is discarded
    /// once rather than trusted against the wrong server).
    static func loadBaseURL() -> String? {
        read(account: baseURLAccount).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func clear() {
        delete(account: account)
        delete(account: baseURLAccount)
    }

    // MARK: - Keychain primitives

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func write(_ data: Data, account: String) {
        let base = query(account)
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func read(account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return data
    }

    private static func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

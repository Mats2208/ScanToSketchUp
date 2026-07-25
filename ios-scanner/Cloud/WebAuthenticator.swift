import Foundation
import AuthenticationServices
import UIKit

/// Wraps `ASWebAuthenticationSession` as an async call: opens `url` in the system's
/// secure in-app browser and returns the callback URL once the provider redirects to
/// the app's custom scheme. Used by the Google SSO flow (no third-party SDK).
@MainActor
final class WebAuthenticator: NSObject, ASWebAuthenticationPresentationContextProviding {

    /// Thrown (as `CloudError` code `"cancelled"`) when the user dismisses the sheet.
    static let cancelledCode = "cancelled"

    private var current: ASWebAuthenticationSession?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url, callbackURLScheme: callbackScheme
            ) { callbackURL, error in
                if let error {
                    if let asError = error as? ASWebAuthenticationSessionError,
                       asError.code == .canceledLogin {
                        continuation.resume(throwing: CloudError(
                            code: Self.cancelledCode, message: "Inicio de sesión cancelado.", httpStatus: nil))
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: CloudError(
                        code: "internal", message: "Sin respuesta del navegador.", httpStatus: nil))
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            current = session
            if !session.start() {
                continuation.resume(throwing: CloudError(
                    code: "internal", message: "No se pudo abrir el navegador.", httpStatus: nil))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first(where: { $0.isKeyWindow }) ?? windows.first ?? ASPresentationAnchor()
    }
}

import SwiftUI
import AuthenticationServices

/// Reusable sign-in form (email/password + Google SSO). Embedded in the Perfil tab when
/// signed out, and presented as a sheet from a scan's "Subir a la nube" when a session
/// is needed. Talks to `app.cloud`.
struct CloudLoginView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    @State private var email = ""
    @State private var password = ""
    @State private var status: Status = .idle
    /// The nonce for the in-flight Apple request; its SHA-256 went into the request,
    /// the raw value is sent to the backend in the completion handler.
    @State private var appleNonce: AppleNonce?
    /// Bumped on a successful sign-in to fire a success haptic (see `.hapticSuccess`).
    @State private var signedInTick = 0

    enum Status: Equatable { case idle, working, failure(String) }

    /// Called after a successful sign-in (e.g. to dismiss a sheet or resume an upload).
    var onSignedIn: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.md) {
                field(title: "Email", text: $email, systemImage: "envelope", secure: false,
                      placeholder: "tu@correo.com")
                field(title: "Contraseña", text: $password, systemImage: "lock", secure: true,
                      placeholder: "Tu contraseña")
            }

            if case .failure(let msg) = status {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(msg).font(AppFont.caption)
                }
                .foregroundStyle(AppColor.danger)
                .padding(Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppColor.danger.opacity(0.12), in: Squircle(Radius.control))
                .accessibilityElement(children: .combine)
            }

            PrimaryButton(title: "Ingresar", systemImage: "arrow.right.circle",
                          isLoading: status == .working) {
                Task { await signIn() }
            }
            .disabled(email.isEmpty || password.isEmpty || status == .working)

            HStack(spacing: Space.sm) {
                Rectangle().fill(AppColor.separator).frame(height: 1)
                Text("o").font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                Rectangle().fill(AppColor.separator).frame(height: 1)
            }

            // Hidden when this build registers no URL scheme for the callback: the
            // auth sheet would open and never return. See CloudConfig.callbackScheme.
            if app.cloud.isGoogleSignInAvailable {
                SecondaryButton(title: "Ingresar con Google", systemImage: "globe") {
                    Task { await signInGoogle() }
                }
                .disabled(status == .working)
            }

            SignInWithAppleButton(.signIn) { request in
                let nonce = AppleNonce.generate()
                appleNonce = nonce
                request.requestedScopes = [.fullName, .email]
                request.nonce = nonce.hashed
            } onCompletion: { result in
                Task { await handleApple(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 52)
            .clipShape(Squircle(Radius.control))
            .disabled(status == .working)
        }
        .hapticSuccess(trigger: signedInTick)
    }

    private func field(title: String, text: Binding<String>, systemImage: String,
                       secure: Bool, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title.uppercased())
                .font(AppFont.caption).fontWeight(.semibold)
                .tracking(0.8)
                .foregroundStyle(AppColor.textSecondary)
                .padding(.horizontal, Space.xs)
            HStack(spacing: Space.md) {
                Image(systemName: systemImage)
                    .font(.callout)
                    .foregroundStyle(AppColor.accent)
                    .frame(width: 22)
                if secure {
                    SecureField(placeholder, text: text).textContentType(.password)
                } else {
                    TextField(placeholder, text: text)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                }
            }
            .font(AppFont.body)
            .padding(Space.md)
            .background(AppColor.surfaceAlt, in: Squircle(Radius.control))
        }
    }

    @MainActor private func signIn() async {
        status = .working
        do {
            try await app.cloud.login(email: email, password: password)
            status = .idle
            signedInTick += 1
            onSignedIn?()
        } catch let e as CloudError {
            status = .failure(e.userMessage)
        } catch {
            status = .failure("No se pudo conectar. Revisá tu conexión.")
        }
    }

    @MainActor private func signInGoogle() async {
        status = .working
        do {
            try await app.cloud.signInWithGoogle()
            status = .idle
            signedInTick += 1
            onSignedIn?()
        } catch let e as CloudError {
            status = e.code == WebAuthenticator.cancelledCode ? .idle : .failure(e.userMessage)
        } catch {
            status = .failure("No se pudo completar el inicio con Google.")
        }
    }

    @MainActor private func handleApple(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            // User dismissing the sheet is not an error worth surfacing.
            if (error as? ASAuthorizationError)?.code == .canceled { status = .idle; return }
            status = .failure("No se pudo completar el inicio con Apple.")
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = cred.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                status = .failure("Apple no devolvió un token válido."); return
            }
            status = .working
            let fullName = cred.fullName.flatMap { name -> String? in
                let s = PersonNameComponentsFormatter().string(from: name)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return s.isEmpty ? nil : s
            }
            do {
                try await app.cloud.signInWithApple(
                    identityToken: token, nonce: appleNonce?.raw, fullName: fullName)
                status = .idle
                signedInTick += 1
                onSignedIn?()
            } catch let e as CloudError {
                status = .failure(e.userMessage)
            } catch {
                status = .failure("No se pudo completar el inicio con Apple.")
            }
        }
    }
}

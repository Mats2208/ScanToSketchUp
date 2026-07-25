import SwiftUI
import StoreKit

/// Perfil tab: app settings + help + about. Account/cloud now lives in its own
/// "Nube" tab; this screen is preferences.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview
    @State private var showingDeleteAccount = false
    @State private var deletingAccount = false
    @State private var deleteError: String?

    /// Support address for this deployment, injected from `SCANSupportEmail` in
    /// Info.plist (see Config/Local.example.xcconfig). Whoever ships a build is the
    /// one who answers the mail, so nothing is hard-coded here.
    private var supportEmail: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "SCANSupportEmail") as? String,
              !value.isEmpty else { return nil }
        return value
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                AppHeader("Ajustes", subtitle: "Preferencias y cuenta")
                    .staggeredAppear(index: 0)
                accountLink.staggeredAppear(index: 1)
                unitsSection(model: $model).staggeredAppear(index: 2)
                toleranceSection(model: $model).staggeredAppear(index: 3)
                legalSection.staggeredAppear(index: 4)
                supportSection.staggeredAppear(index: 5)
                if model.cloud.isSignedIn { accountActionsSection.staggeredAppear(index: 6) }
                debugSection(model: $model).staggeredAppear(index: 7)
                helpSection.staggeredAppear(index: 8)
                aboutSection.staggeredAppear(index: 9)
            }
            .padding(Space.lg)
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .appRootChrome()
        .alert("Borrar cuenta", isPresented: $showingDeleteAccount) {
            Button("Borrar cuenta", role: .destructive) { deleteAccount() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se eliminará tu cuenta y tus escaneos de la nube de forma permanente. Esta acción no se puede deshacer.")
        }
        .alert("No se pudo borrar la cuenta",
               isPresented: Binding(get: { deleteError != nil },
                                    set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    // MARK: Reusable row

    private func settingsRow(_ title: String, icon: String, tint: Color = AppColor.accent) -> some View {
        Card {
            HStack(spacing: Space.md) {
                IconTile(systemImage: icon, tint: tint, size: 44)
                Text(title).font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    // MARK: Legal

    private var legalSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Legal")
            NavigationLink {
                LegalDocumentView(title: "Privacidad", resource: "privacy-policy")
            } label: { settingsRow("Política de privacidad", icon: "hand.raised.fill") }
                .buttonStyle(.spring)
            NavigationLink {
                LegalDocumentView(title: "Términos", resource: "terms-of-service")
            } label: { settingsRow("Términos y condiciones", icon: "doc.text.fill") }
                .buttonStyle(.spring)
        }
    }

    // MARK: Support

    private var supportSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Soporte")
            // Hidden when the build has no support address configured, rather than
            // opening an empty mail draft.
            if let supportEmail {
                Button {
                    if let url = URL(string: "mailto:\(supportEmail)?subject=Soporte%20ScanToSketchUp") {
                        openURL(url)
                    }
                } label: { settingsRow("Contactar soporte", icon: "envelope.fill") }
                    .buttonStyle(.spring)
            }
            Button { requestReview() } label: {
                settingsRow("Calificar la app", icon: "star.fill", tint: AppColor.warning)
            }
                .buttonStyle(.spring)
        }
    }

    // MARK: Account actions (delete)

    private var accountActionsSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Cuenta")
            Button(role: .destructive) { showingDeleteAccount = true } label: {
                settingsRow("Borrar cuenta", icon: "trash.fill", tint: AppColor.danger)
            }
            .buttonStyle(.spring)
            .disabled(deletingAccount)
        }
    }

    /// Deletes the account server-side (`DELETE /v1/account`, App Store 5.1.1(v)). On
    /// success `cloud.deleteAccount()` signs out and clears local cloud state, so the
    /// "Cuenta" section disappears; on failure the session is kept and an error is shown.
    private func deleteAccount() {
        deletingAccount = true
        Task {
            defer { deletingAccount = false }
            do {
                try await model.cloud.deleteAccount()
            } catch let e as CloudError {
                deleteError = e.userMessage
            } catch {
                deleteError = "No se pudo conectar. Revisá tu conexión e intentá de nuevo."
            }
        }
    }

    // MARK: Account (compact link into the Nube tab)

    private var accountLink: some View {
        Button { model.selectedTab = .cloud } label: {
            Card {
                HStack(spacing: Space.md) {
                    Avatar(email: model.cloud.userEmail, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(accountTitle)
                            .font(AppFont.headline).foregroundStyle(AppColor.textPrimary).lineLimit(1)
                        Text(accountSubtitle)
                            .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
        }
        .buttonStyle(.spring)
    }

    private var accountTitle: String {
        guard model.cloud.isCloudConfigured else { return "Sin nube" }
        return model.cloud.isSignedIn ? (model.cloud.userEmail ?? "Cuenta") : "Conectá tu nube"
    }

    private var accountSubtitle: String {
        guard model.cloud.isCloudConfigured else { return "Esta app funciona sin cuenta" }
        return model.cloud.isSignedIn ? "Sesión iniciada" : "Iniciá sesión para sincronizar"
    }

    // MARK: Settings

    private func unitsSection(model: Bindable<AppModel>) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Unidades de visualización")
            Card(padding: Space.sm) {
                SoftSegmented(options: DisplayUnit.allCases, selection: model.displayUnit) {
                    $0.displayName
                }
            }
            Text("Solo afecta cómo se muestran las medidas. El paquete siempre se exporta en metros.")
                .font(AppFont.caption).foregroundStyle(AppColor.textSecondary).padding(.horizontal, Space.xs)
        }
    }

    private func toleranceSection(model: Bindable<AppModel>) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Tolerancia de medida")
            Card {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack {
                        Text("Aceptar hasta").font(AppFont.body).foregroundStyle(AppColor.textPrimary)
                        Spacer()
                        Text(String(format: "±%.1f%%", model.wrappedValue.toleranceFraction * 100))
                            .font(AppFont.metric).foregroundStyle(AppColor.accent)
                    }
                    SoftSlider(value: model.toleranceFraction, range: 0.005...0.05, step: 0.005)
                    Text("Una medida de control por debajo de este error se marca como verificada.")
                        .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                }
            }
        }
    }

    private func debugSection(model: Bindable<AppModel>) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Depuración")
            Card {
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack {
                        Text("Exportar malla cruda (.ply)").font(AppFont.body)
                            .foregroundStyle(AppColor.textPrimary)
                        Spacer()
                        SoftToggle(isOn: model.exportRawMesh)
                    }
                    Text("Agrega un botón en Exportar para compartir la malla densa del LiDAR, útil para diagnosticar objetos que no se detectan.")
                        .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                }
            }
        }
    }

    private var helpSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Ayuda")
            Button { model.requestOnboarding() } label: {
                Card {
                    HStack(spacing: Space.md) {
                        IconTile(systemImage: "sparkles", tint: AppColor.accent, size: 44)
                        Text("Ver tutorial de nuevo").font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right").font(AppFont.callout)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
            .buttonStyle(.spring)
        }
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Acerca de")
            Card {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.md) {
                        IconTile(systemImage: "cube.transparent", tint: AppColor.accent, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ScanToSketchUp").font(AppFont.headline)
                                .foregroundStyle(AppColor.textPrimary)
                            Text("Escaneá con LiDAR y exportá un canvas 3D métrico para SketchUp.")
                                .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                        }
                    }
                    Divider()
                    MetricRow(label: "Versión", value: appVersion)
                    MetricRow(label: "Formato", value: "scanpkg \(ScanPkg.formatVersion)")
                }
            }
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }
}

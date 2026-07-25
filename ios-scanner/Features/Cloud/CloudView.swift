import SwiftUI

/// Nube — the cloud/account hub. Sign in, see your session, and a live summary of
/// what's synced (`GET /v1/scans`). The full per-folder list lives in Biblioteca;
/// this tab is about the account and sync state, not a second list.
struct CloudView: View {
    @Environment(AppModel.self) private var app
    @State private var state: LoadState = .idle

    enum LoadState: Equatable { case idle, loading, loaded, failed(String) }

    /// Cloud scans come from the shared `CloudService` cache (one fetch, TTL-gated) —
    /// this tab no longer hits the API on every appearance.
    private var cloudScans: [CloudScan] { app.cloud.cachedScans }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                AppHeader("Nube", subtitle: "Sincronización y cuenta")
                if !app.cloud.isCloudConfigured {
                    notConfigured
                } else if app.cloud.isSignedIn {
                    accountCard
                    syncCard
                    Button("Cerrar sesión", systemImage: "rectangle.portrait.and.arrow.right") {
                        app.cloud.logout(); state = .idle
                    }
                    .font(AppFont.callout).foregroundStyle(AppColor.danger)
                    .frame(maxWidth: .infinity)
                } else {
                    signedOut
                }
            }
            .padding(Space.lg)
            .padding(.bottom, Space.xxl)
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .task(id: app.cloud.isSignedIn) { await loadIfSignedIn() }
        .hapticSuccess(trigger: app.cloud.isSignedIn)
        .appRootChrome()
    }

    // MARK: - Signed in

    private var accountCard: some View {
        Card {
            HStack(spacing: Space.md) {
                Avatar(email: app.cloud.userEmail, size: 56)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(app.cloud.userEmail ?? "Cuenta")
                        .font(AppFont.headline).foregroundStyle(AppColor.textPrimary).lineLimit(1)
                    StatusPill(text: "Sesión iniciada", tone: .success, systemImage: "checkmark.seal.fill")
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private var syncCard: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SectionHeader(title: "Sincronización")
            Card {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(alignment: .top, spacing: Space.lg) {
                        syncMetric(value: cloudScans.count, label: "en la nube", icon: "checkmark.icloud.fill",
                                   tint: AppColor.success)
                        syncMetric(value: pendingCount, label: "sin subir", icon: "icloud.and.arrow.up",
                                   tint: AppColor.warning)
                    }
                    switch state {
                    case .loading:
                        HStack(spacing: Space.sm) { ProgressView(); Text("Actualizando…")
                            .font(AppFont.caption).foregroundStyle(AppColor.textSecondary) }
                    case .failed(let m):
                        Text(m).font(AppFont.caption).foregroundStyle(AppColor.danger)
                    default:
                        EmptyView()
                    }
                    Button { app.selectedTab = .library } label: {
                        HStack {
                            Text("Ver todos en Biblioteca").font(AppFont.callout).fontWeight(.semibold)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(AppColor.accent)
                    }
                    .buttonStyle(.spring)
                }
            }
        }
    }

    private func syncMetric(value: Int, label: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Image(systemName: icon).font(.title3).foregroundStyle(tint)
            MetricText(text: "\(value)", font: AppFont.title)
            Text(label).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Local projects with a scan that aren't in the cloud yet. We correlate by id:
    /// a project uploads with `scanId == project.id`, and the backend keeps that as the
    /// `CloudScan.id` (CLOUD_API.md §4), so "not in cachedScans" == "sin subir".
    private var pendingCount: Int {
        let cloudIDs = Set(cloudScans.map { $0.id.uppercased() })
        return app.projects.filter { $0.hasScan && !cloudIDs.contains($0.id.uuidString.uppercased()) }.count
    }

    // MARK: - Signed out

    private var signedOut: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            GradientCard {
                VStack(alignment: .leading, spacing: Space.md) {
                    Image(systemName: "cloud.fill").font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(.white.opacity(0.18), in: Squircle(Radius.control))
                    Text("Conectá tu nube").font(AppFont.title).foregroundStyle(.white)
                    Text("Subí tus escaneos y abrilos directo en SketchUp, sin mover archivos.")
                        .font(AppFont.callout).foregroundStyle(.white.opacity(0.9))
                }
            }
            CloudLoginView()
        }
    }

    // MARK: - No backend configured

    /// This build ships without a cloud backend — the default for anyone who clones
    /// the project. Deliberately not framed as an error: the whole capture → measure →
    /// export loop works offline, and the cloud is an optional convenience.
    private var notConfigured: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            GradientCard {
                VStack(alignment: .leading, spacing: Space.md) {
                    Image(systemName: "iphone.and.arrow.forward")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(.white.opacity(0.18), in: Squircle(Radius.control))
                    Text("Funciona sin cuenta").font(AppFont.title).foregroundStyle(.white)
                    Text("Escanear, medir y exportar tu .scanpkg no necesitan servidor. "
                         + "Compartilo por AirDrop o Archivos y abrilo en SketchUp.")
                        .font(AppFont.callout).foregroundStyle(.white.opacity(0.9))
                }
            }

            Card {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.md) {
                        IconTile(systemImage: "server.rack", tint: AppColor.textSecondary, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sin servidor configurado")
                                .font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                            Text("Esta compilación no apunta a ninguna nube.")
                                .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                        }
                        Spacer()
                    }
                    Divider().overlay(AppColor.separator)
                    Text("La sincronización es opcional y cada equipo hospeda la suya: "
                         + "no existe un servidor compartido. Si recibiste esta app de "
                         + "alguien, pedile la dirección de su servidor; si la compilaste "
                         + "vos, configurala antes de compilar.")
                        .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Load

    @MainActor private func loadIfSignedIn() async {
        guard app.cloud.isCloudConfigured, app.cloud.isSignedIn else { state = .idle; return }
        if !app.cloud.libraryLoaded { state = .loading }
        do { try await app.cloud.loadLibraryIfNeeded(); state = .loaded }
        catch { state = .failed("No se pudo actualizar la sincronización.") }
    }
}

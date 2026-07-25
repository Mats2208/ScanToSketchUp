import SwiftUI

/// Inicio — a rich, varied dashboard. Distinct modules (not one repeated card): a
/// gradient hero CTA, colored quick-start method cards, tinted stat tiles, a cloud
/// status banner, and thumbnail-led recent projects.
/// Wrapper so quick-start navigation (item-based push) doesn't collide with the
/// value-based `navigationDestination(for: ScanProject.self)` used by recents.
private struct QuickScan: Hashable { let project: ScanProject }

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var showingNewProject = false
    @State private var quickScan: QuickScan?

    private var projects: [ScanProject] {
        app.projects
            .filter { !$0.isHiddenFromRecents }
            .sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
    }
    private var scannedCount: Int { app.projects.filter(\.hasScan).count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                AppHeader("ScanToSketchUp", subtitle: "Bienvenido") { profileButton }
                heroCTA
                quickStart
                statsStrip
                cloudBanner
                recentSection
            }
            .padding(Space.lg)
            .padding(.bottom, Space.xxl)
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .navigationDestination(for: ScanProject.self) { ScanReviewView(project: $0) }
        .navigationDestination(item: $quickScan) { ScanReviewView(project: $0.project, autoScan: true) }
        .sheet(isPresented: $showingNewProject) { NewProjectSheet() }
        .hapticSelection(trigger: showingNewProject)
        .appRootChrome()
    }

    /// Hidden in local mode: a person glyph labelled "Cuenta" on every screen of a
    /// build that has no accounts is a promise the app cannot keep.
    @ViewBuilder private var profileButton: some View {
        if app.cloud.isCloudConfigured {
            Button { app.selectedTab = .cloud } label: {
                Avatar(email: app.cloud.userEmail, size: 40).floating(0.4)
            }
            .accessibilityLabel("Cuenta")
        }
    }

    /// Quick-start: create a project with this engine and jump straight into scanning.
    private func quickStart(_ engine: ScanEngine, name: String) {
        quickScan = QuickScan(project: app.createProject(name: name, engine: engine))
    }

    // MARK: - Hero CTA

    private var heroCTA: some View {
        Button { showingNewProject = true } label: {
            HStack(spacing: Space.lg) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(.white.opacity(0.18), in: Squircle(20))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nuevo escaneo").font(AppFont.title).foregroundStyle(.white)
                    Text("Capturá una pared, esquina o cuarto.")
                        .font(AppFont.callout).foregroundStyle(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.brandGradient, in: Squircle(Radius.hero))
            .glow(AppColor.accent, strength: 0.8)
        }
        .buttonStyle(.spring)
    }

    // MARK: - Quick start method cards (distinct colors per engine)

    @ViewBuilder private var quickStart: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SectionHeader(title: "Empezá rápido")
            HStack(spacing: Space.md) {
                methodCard(.roomPlan, title: "Cuarto", caption: "RoomPlan")
                methodCard(.mesh, title: "Malla", caption: "LiDAR")
            }
        }
    }

    private func methodCard(_ engine: ScanEngine, title: String, caption: String) -> some View {
        Button { quickStart(engine, name: title) } label: {
            VStack(alignment: .leading, spacing: Space.sm) {
                Image(systemName: engine.systemImage)
                    .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.2), in: Squircle(14))
                Spacer(minLength: Space.sm)
                Text(title).font(AppFont.headline).foregroundStyle(.white)
                Text(caption).font(AppFont.caption).foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            .padding(Space.lg)
            .background(engine.defaultScanType.gradient, in: Squircle(Radius.card))
            .glow(engine.defaultScanType.tint, strength: 0.4)
        }
        .buttonStyle(.spring)
    }

    // MARK: - Stats (each tile a distinct tint)

    private var statsStrip: some View {
        HStack(spacing: Space.md) {
            statTile(value: app.projects.count, label: "proyectos",
                     icon: "square.stack.3d.up.fill", tint: AppColor.accent)
            statTile(value: scannedCount, label: "escaneados",
                     icon: "checkmark.seal.fill", tint: AppColor.success)
            statTile(value: app.projects.count - scannedCount, label: "pendientes",
                     icon: "viewfinder", tint: AppColor.warning)
        }
    }

    private func statTile(value: Int, label: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Image(systemName: icon).font(.callout).foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14), in: Squircle(12))
            MetricText(text: "\(value)", font: AppFont.title)
            Text(label).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.lg)
        .background(AppColor.surface, in: Squircle(Radius.card))
        .floating(0.6)
    }

    // MARK: - Cloud banner (distinct treatment by state)

    @ViewBuilder private var cloudBanner: some View {
        if !app.cloud.isCloudConfigured {
            // No backend in this build: say nothing rather than advertise a feature
            // that isn't there. The Nube tab explains it for anyone who looks.
            EmptyView()
        } else if app.cloud.isSignedIn {
            HStack(spacing: Space.md) {
                Image(systemName: "checkmark.icloud.fill").font(.title3).foregroundStyle(AppColor.success)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nube conectada").font(AppFont.subheadline).fontWeight(.semibold)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(app.cloud.userEmail ?? "").font(AppFont.caption)
                        .foregroundStyle(AppColor.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(Space.md)
            .background(AppColor.success.opacity(0.12), in: Squircle(Radius.card))
        } else {
            Button { app.selectedTab = .cloud } label: {
                HStack(spacing: Space.md) {
                    Image(systemName: "cloud.fill").font(.title3).foregroundStyle(AppColor.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Conectá tu nube").font(AppFont.subheadline).fontWeight(.semibold)
                            .foregroundStyle(AppColor.textPrimary)
                        Text("Iniciá sesión para sincronizar y abrir en SketchUp.")
                            .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    Text("Conectar").font(AppFont.caption).fontWeight(.bold)
                        .foregroundStyle(AppColor.accent)
                        .padding(.horizontal, Space.md).padding(.vertical, Space.xs)
                        .background(AppColor.accentSoft, in: Capsule())
                }
                .padding(Space.md)
                .background(AppColor.surface, in: Squircle(Radius.card))
                .floating(0.5)
            }
            .buttonStyle(.spring)
        }
    }

    // MARK: - Recents (thumbnail-led)

    @ViewBuilder private var recentSection: some View {
        // Only shown once there are projects — when empty, the hero + quick-start
        // cards already guide the user, so no sad empty block bleeding under the bar.
        if !projects.isEmpty {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack {
                    SectionHeader(title: "Recientes")
                    Spacer()
                    Button("Ver todos") { app.selectedTab = .library }
                        .font(AppFont.caption).fontWeight(.semibold).foregroundStyle(AppColor.accent)
                }
                ForEach(Array(projects.prefix(4).enumerated()), id: \.element.id) { index, project in
                    NavigationLink(value: project) { RecentRow(project: project) }
                        .buttonStyle(.spring)
                        .staggeredAppear(index: index)
                        .contextMenu {
                            Button {
                                withAnimation(.spring) { app.hideFromRecents(project) }
                            } label: { Label("Quitar de recientes", systemImage: "eye.slash") }
                        }
                }
            }
        }
    }
}

/// A recent-project card: a gradient thumbnail panel, name, status chip and date.
private struct RecentRow: View {
    let project: ScanProject

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: project.resolvedEngine.systemImage)
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(project.scanType.gradient, in: Squircle(16))
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary).lineLimit(1)
                if project.hasScan {
                    StatusPill(text: "Escaneado", tone: .success, systemImage: "checkmark")
                } else {
                    StatusPill(text: "Sin escanear", tone: .neutral, systemImage: "viewfinder")
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(AppColor.textSecondary)
        }
        .padding(Space.md)
        .background(AppColor.surface, in: Squircle(Radius.card))
        .floating(0.6)
    }
}

import SwiftUI

/// Builds the `.scanpkg`, shows its info, and exports it via two explicit paths:
/// "Compartir" (AirDrop, Mail, Drive…) and "Guardar en Archivos" (document picker).
struct ExportView: View {
    @Environment(AppModel.self) private var app
    let builder: ScanPackageBuilder
    let projectName: String
    var rawMesh: MeshSample? = nil

    @State private var built: ScanPackageBuilder.Package?
    @State private var status: Status = .idle

    enum Status: Equatable {
        case idle, working, success(String), failure(String)
    }

    private let service = FileExportService()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                ScreenTitle(title: "Exportar", subtitle: projectName)
                    .staggeredAppear(index: 0)
                packageCard.staggeredAppear(index: 1)
                secondaryActions.staggeredAppear(index: 2)
                statusCard.staggeredAppear(index: 3)
            }
            .padding(Space.lg)
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .navigationTitle("Exportar")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { exportBar }
        .hapticSuccess(trigger: didSucceed)
        .task { buildIfNeeded() }
    }

    private var packageCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.md) {
                    IconTile(systemImage: "shippingbox.fill", tint: AppColor.accent, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(projectName).scanpkg").font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary).lineLimit(1)
                        Text("Paquete métrico listo para SketchUp")
                            .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                    }
                }
                if let package = built {
                    Divider()
                    MetricRow(label: "Tamaño", value: byteString(package.byteCount))
                    HStack {
                        Text("SHA-256").font(AppFont.body).foregroundStyle(AppColor.textSecondary)
                        Spacer()
                        Text(String(package.sha256.prefix(20)) + "…")
                            .font(AppFont.caption.monospaced()).foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
        }
    }

    // Primary export CTA — pinned to the bottom on a solid canvas bar with a
    // hairline top border (v3: no glass, no material).
    private var exportBar: some View {
        PrimaryButton(title: "Compartir (AirDrop, Mail…)", systemImage: "square.and.arrow.up",
                      isLoading: status == .working, glowTint: AppColor.accent) {
            Task { await run(.shareSheet) }
        }
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.md)
        .padding(.bottom, Space.sm)
        .background(AppColor.canvas)
        .overlay(alignment: .top) {
            Rectangle().fill(AppColor.separator).frame(height: 1)
        }
    }

    private var secondaryActions: some View {
        VStack(spacing: Space.md) {
            SecondaryButton(title: "Guardar en Archivos", systemImage: "folder") {
                Task { await run(.filesApp) }
            }
            Button {
                Task { await shareOBJ() }
            } label: {
                Card {
                    HStack(spacing: Space.md) {
                        IconTile(systemImage: "cube.transparent", tint: AppColor.accent, size: 40)
                        Text("Comparar en 3D (.obj)").font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Spacer()
                        Image(systemName: "square.and.arrow.up").font(AppFont.callout)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
            .buttonStyle(.spring)
            if app.exportRawMesh, let rawMesh, !rawMesh.faces.isEmpty {
                Button {
                    Task { await shareRaw(rawMesh) }
                } label: {
                    Card {
                        HStack(spacing: Space.md) {
                            IconTile(systemImage: "point.3.connected.trianglepath.dotted",
                                     tint: AppColor.warning, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Malla cruda del LiDAR (.ply)").font(AppFont.headline)
                                    .foregroundStyle(AppColor.textPrimary)
                                Text("Diagnóstico de objetos no detectados")
                                    .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                            }
                            Spacer()
                        }
                    }
                }
                .buttonStyle(.spring)
            }
        }
    }

    @ViewBuilder private var statusCard: some View {
        switch status {
        case .idle, .working:
            Text("El .scanpkg se genera en el dispositivo y se comparte con su verificación SHA-256.")
                .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
        case .success(let msg):
            Card { Label(msg, systemImage: "checkmark.circle.fill").foregroundStyle(AppColor.success) }
        case .failure(let msg):
            Card { Label(msg, systemImage: "xmark.octagon.fill").foregroundStyle(AppColor.danger) }
        }
    }

    private var didSucceed: Bool {
        if case .success = status { return true }
        return false
    }

    private func buildIfNeeded() {
        guard built == nil else { return }
        built = try? builder.build()
    }

    @MainActor
    private func run(_ destination: ExportDestination) async {
        status = .working
        do {
            let package = try built ?? builder.build()
            built = package
            guard let exporter = service.exporter(for: destination) else {
                status = .failure("Destino no disponible"); return
            }
            try await exporter.export(packageURL: package.url,
                                      sidecarURLs: [package.sidecarURL].compactMap { $0 })
            status = .success("Exportado (\(byteString(package.byteCount)))")
        } catch {
            status = .failure(String(describing: error))
        }
    }

    @MainActor
    private func shareOBJ() async {
        status = .working
        do {
            let url = try OBJExporter.writeTemp(scene: builder.scene, name: projectName)
            try await ShareSheetExporter().export(packageURL: url, sidecarURLs: [])
            status = .success("Modelo .obj compartido para comparar")
        } catch {
            status = .failure(String(describing: error))
        }
    }

    @MainActor
    private func shareRaw(_ mesh: MeshSample) async {
        status = .working
        do {
            let url = try RawMeshExporter.writeTemp(sample: mesh, name: projectName)
            try await ShareSheetExporter().export(packageURL: url, sidecarURLs: [])
            status = .success("Malla cruda compartida (\(mesh.faces.count) caras)")
        } catch {
            status = .failure(String(describing: error))
        }
    }

    private func byteString(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

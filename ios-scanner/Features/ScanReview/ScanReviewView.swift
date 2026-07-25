import SwiftUI

/// Review screen: shows detected surfaces (with confidence), control measurements,
/// lets the user add a manual control measurement, and navigates to export.
struct ScanReviewView: View {
    @Environment(AppModel.self) private var app
    @State private var model: ScanReviewModel
    @State private var showingAddControl = false
    @State private var showingScanner = false
    @State private var showingRoomScan = false
    @State private var showingPreview = false
    @State private var showingCloudLogin = false
    @State private var cloudStatus: CloudStatus = .idle
    @State private var uploadedScan: CloudScan?
    @State private var foldersForPicker: [CloudFolder] = []

    enum CloudStatus: Equatable { case idle, working, done(String), failed(String) }

    private let capabilities = DeviceCapabilityService().capabilities()

    /// When true (quick-start from Inicio), the matching scanner opens automatically
    /// on first appear, so the user goes straight to capturing.
    private let autoScan: Bool
    @State private var didAutoScan = false

    init(project: ScanProject, autoScan: Bool = false) {
        _model = State(initialValue: ScanReviewModel(project: project))
        self.autoScan = autoScan
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                heroCard
                scanSection
                if !model.isSynthetic { cloudSection }
                previewButton
                surfacesSection
                openingsSection
                measurementsSection
            }
            .padding(Space.lg)
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .navigationTitle(model.project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { loadPersistedScanIfNeeded() }
        .onAppear {
            guard autoScan, !didAutoScan, capabilities.isScanningSupported else { return }
            didAutoScan = true
            if model.project.resolvedEngine == .roomPlan && capabilities.supportsRoomPlan {
                showingRoomScan = true
            } else {
                showingScanner = true
            }
        }
        // v3: semantic haptics on the meaningful state changes of this screen.
        .hapticImpact(trigger: showingScanner)
        .hapticImpact(trigger: showingRoomScan)
        .hapticSelection(trigger: showingPreview)
        .hapticSelection(trigger: showingAddControl)
        .hapticSuccess(trigger: cloudStatus)
        .safeAreaInset(edge: .bottom) {
            // v3 CTA: PrimaryButton-styled export, painted with the scan type's
            // gradient + colored glow. The bar is a SOLID canvas surface (no glass),
            // separated from the content by a top hairline.
            NavigationLink {
                ExportView(builder: model.makeBuilder(objectModelUSDZ: localUSDZData()),
                           projectName: model.project.name,
                           rawMesh: model.rawMesh)
            } label: {
                HStack(spacing: Space.sm) {
                    Image(systemName: "square.and.arrow.up")
                    Text("Exportar .scanpkg").font(AppFont.headline)
                }
                .frame(maxWidth: .infinity).frame(height: 52)
                .foregroundStyle(.white)
                .background(model.project.scanType.gradient, in: Squircle(Radius.control))
                .glow(model.project.scanType.tint, strength: 0.7)
            }
            .buttonStyle(.spring)
            .padding(Space.lg)
            .background(
                AppColor.canvas
                    .overlay(alignment: .top) {
                        Rectangle().fill(AppColor.separator).frame(height: 1)
                    }
                    .ignoresSafeArea(edges: .bottom)
            )
        }
        .sheet(isPresented: $showingAddControl) {
            AddControlSheet { label, captured, real in
                model.addControl(label: label, captured: captured, real: real,
                                 toleranceFraction: app.toleranceFraction)
                persistScan()
            }
        }
        .fullScreenCover(isPresented: $showingScanner) {
            ScannerView(scanType: model.project.scanType) { scene, raw in
                model.replaceScene(scene, raw: raw); persistScan()
            }
        }
        #if canImport(RoomPlan)
        .fullScreenCover(isPresented: $showingRoomScan) {
            RoomScanView { scene, raw, usdz in
                model.replaceScene(scene, raw: raw)
                persistScan()
                if let usdz { app.attachPreviewModel(from: usdz, to: model.project) }
            }
        }
        #endif
        .sheet(isPresented: $showingPreview) {
            // RoomPlan scans get their own polished USDZ (QuickLook); Mesh scans use the
            // parametric SceneKit preview built from the normalized scene. QLPreview inside a
            // sheet shows no nav bar / Done button, so we overlay an explicit close control.
            ZStack(alignment: .topTrailing) {
                if let usdz = app.previewModelURL(for: model.project) {
                    USDZPreviewView(url: usdz).ignoresSafeArea()
                } else {
                    ScenePreviewView(scene: model.scene)
                }
                Button { showingPreview = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.4))
                        .padding(Space.md)
                }
                .accessibilityLabel("Cerrar vista previa")
            }
        }
        .sheet(item: $uploadedScan) { _ in
            FolderPickerSheet(initialFolders: foldersForPicker, currentFolderId: nil) { folderId in
                Task { await fileUploadedScan(to: folderId) }
            }
        }
        .sheet(isPresented: $showingCloudLogin) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        Text("Iniciá sesión para subir este escaneo a la nube.")
                            .font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
                        CloudLoginView {
                            showingCloudLogin = false
                            Task { await uploadToCloud() }
                        }
                    }
                    .padding(Space.lg)
                }
                .background(AppColor.background.ignoresSafeArea())
                .navigationTitle("Nube").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") { showingCloudLogin = false }
                    }
                }
            }
        }
    }

    // MARK: - Cloud upload (per scan)

    /// Hidden entirely when this build has no backend — the export/share path above
    /// is then the whole story, and an "upload" row would only lead to a dead end.
    @ViewBuilder private var cloudSection: some View {
        if app.cloud.isCloudConfigured { cloudUploadSection }
    }

    private var cloudUploadSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SectionHeader(title: "Nube")
            Button {
                if app.cloud.isSignedIn { Task { await uploadToCloud() } }
                else { showingCloudLogin = true }
            } label: {
                Card {
                    HStack(spacing: Space.md) {
                        IconTile(systemImage: cloudIcon, tint: cloudTint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cloudTitle).font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                            Text(cloudSubtitle).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                        }
                        Spacer(minLength: Space.sm)
                        if cloudStatus == .working { ProgressView() }
                        else {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(AppColor.textSecondary)
                        }
                    }
                }
            }
            .buttonStyle(.spring)
            .disabled(cloudStatus == .working)
        }
    }

    private var cloudIcon: String {
        switch cloudStatus {
        case .done: return "checkmark.icloud.fill"
        case .failed: return "exclamationmark.icloud.fill"
        default: return "icloud.and.arrow.up.fill"
        }
    }
    private var cloudTint: Color {
        switch cloudStatus {
        case .done: return AppColor.success
        case .failed: return AppColor.danger
        default: return AppColor.accent
        }
    }
    private var cloudTitle: String {
        switch cloudStatus {
        case .done: return "Subido a la nube"
        case .failed: return "No se pudo subir"
        default: return app.cloud.isSignedIn ? "Subir a la nube" : "Subir a la nube (iniciar sesión)"
        }
    }
    private var cloudSubtitle: String {
        switch cloudStatus {
        case .done(let m): return m
        case .failed(let m): return m
        default: return "Abrilo directo en SketchUp, sin mover archivos."
        }
    }

    /// The project's local preview USDZ bytes, if any — travels as `object_model.usdz`
    /// (CP-0004) so the 3D preview survives the cloud round-trip.
    private func localUSDZData() -> Data? {
        app.previewModelURL(for: model.project).flatMap { try? Data(contentsOf: $0) }
    }

    @MainActor private func uploadToCloud() async {
        cloudStatus = .working
        do {
            let builder = model.makeBuilder(objectModelUSDZ: localUSDZData())
            let package = try builder.build()
            let scan = try await app.cloud.upload(package: package, manifest: builder.manifest)
            cloudStatus = .done("Disponible como “\(scan.projectName)”.")
            // Offer to file it into a folder (upload takes no folderId; we chain a PATCH).
            foldersForPicker = (try? await app.cloud.listFolders()) ?? []
            uploadedScan = scan
        } catch let e as CloudError {
            cloudStatus = .failed(e.userMessage)
        } catch {
            cloudStatus = .failed("Error al subir. Reintentá.")
        }
    }

    @MainActor private func fileUploadedScan(to folderId: String?) async {
        guard let scan = uploadedScan, let folderId else { return }
        if let updated = try? await app.cloud.moveScan(id: scan.id, toFolder: folderId) {
            cloudStatus = .done("Disponible como “\(updated.projectName)”.")
        }
    }

    // MARK: - Persistence

    private func loadPersistedScanIfNeeded() {
        guard model.isSynthetic, let saved = app.loadScan(for: model.project) else { return }
        model.applySaved(saved)
    }

    private func persistScan() {
        guard !model.isSynthetic else { return }
        app.saveScan(SavedScan(scene: model.scene, measurements: model.measurements),
                     for: model.project)
    }

    /// v2 hero: the project's identity card, painted with its type gradient, with
    /// live counts of what the scan detected (digits roll on change).
    private var heroCard: some View {
        let type = model.project.scanType
        let walls = model.scene.surfaces.filter { $0.type == .wall }
        let mainArea = walls.first.map { $0.widthM * $0.heightM } ?? 0

        return VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Image(systemName: type.systemImage)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 52, height: 52)
                    .background(.white.opacity(0.18), in: Squircle(Radius.control))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.project.name)
                        .font(AppFont.title).foregroundStyle(.white)
                        .lineLimit(2)
                    Text(type.displayName)
                        .font(AppFont.caption).foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
            }
            HStack(alignment: .top, spacing: Space.md) {
                heroMetric(value: String(format: "%.1f m²", mainArea), label: "pared ppal.")
                heroMetric(value: "\(walls.count)", label: walls.count == 1 ? "pared" : "paredes")
                heroMetric(value: "\(model.scene.openings.count)", label: "aberturas")
                heroMetric(value: "\(model.scene.objects.count)", label: "objetos")
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(type.gradient, in: Squircle(Radius.hero))
        .glow(type.tint, strength: 0.6)
        .accessibilityElement(children: .combine)
    }

    private func heroMetric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MetricText(text: value, color: .white)
            Text(label).font(AppFont.caption).foregroundStyle(.white.opacity(0.8))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var scanSection: some View {
        if capabilities.isScanningSupported {
            // Motor directo: se escanea con el motor elegido al crear el proyecto.
            // RoomPlan cae a malla si el dispositivo no lo soporta.
            let useRoomPlan = model.project.resolvedEngine == .roomPlan && capabilities.supportsRoomPlan
            VStack(spacing: Space.md) {
                if useRoomPlan {
                    scanCard(
                        icon: ScanEngine.roomPlan.systemImage,
                        title: model.isSynthetic ? "Escanear cuarto (RoomPlan)" : "Volver a escanear",
                        subtitle: ScanEngine.roomPlan.subtitle,
                        accent: true
                    ) { showingRoomScan = true }
                } else {
                    scanCard(
                        icon: ScanEngine.mesh.systemImage,
                        title: model.isSynthetic ? "Escanear con LiDAR" : "Volver a escanear",
                        subtitle: model.isSynthetic ? ScanEngine.mesh.subtitle
                                                    : "Reemplazá la geometría con un nuevo escaneo.",
                        accent: true
                    ) { showingScanner = true }
                }
            }
        } else {
            Card {
                Label("Sin LiDAR: escena de demostración", systemImage: "cube.transparent")
                    .font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    private func scanCard(icon: String, title: String, subtitle: String,
                          accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Card {
                HStack(spacing: Space.md) {
                    IconTile(systemImage: icon,
                             tint: accent ? AppColor.accent : AppColor.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                        Text(subtitle).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: Space.sm)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
        }
        .buttonStyle(.spring)
    }

    private var previewButton: some View {
        Button { showingPreview = true } label: {
            Card {
                HStack(spacing: Space.md) {
                    IconTile(systemImage: "rotate.3d", tint: AppColor.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Vista previa 3D").font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text("Verificá escala y orientación antes de exportar.")
                            .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: Space.sm)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
        }
        .buttonStyle(.spring)
    }

    private var surfacesSection: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SectionHeader(title: "Superficies detectadas")
            ForEach(Array(model.scene.surfaces.enumerated()), id: \.element.id) { index, s in
                Card {
                    VStack(alignment: .leading, spacing: Space.md) {
                        HStack(spacing: Space.md) {
                            IconTile(systemImage: surfaceIcon(s),
                                     tint: SurfaceStyle.tint(id: s.id, type: s.type))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(surfaceName(s))
                                    .font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                                Text(surfaceKind(s))
                                    .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                            }
                            Spacer(minLength: Space.sm)
                            ConfidenceBadge(confidence: s.confidence)
                        }
                        Rectangle().fill(AppColor.separator).frame(height: 1)
                        MetricRow(label: "Dimensiones",
                                  value: UnitFormatter.dimensions(widthM: s.widthM, heightM: s.heightM,
                                                                  unit: app.displayUnit))
                        if s.thicknessM > 0 {
                            MetricRow(label: "Espesor",
                                      value: UnitFormatter.string(meters: s.thicknessM, unit: app.displayUnit))
                        }
                    }
                }
                .staggeredAppear(index: index)
            }
        }
    }

    @ViewBuilder private var openingsSection: some View {
        if !model.scene.openings.isEmpty {
            VStack(alignment: .leading, spacing: Space.md) {
                SectionHeader(title: "Aberturas detectadas")
                ForEach(Array(model.scene.openings.enumerated()), id: \.element.id) { index, o in
                    Card {
                        HStack(spacing: Space.md) {
                            IconTile(systemImage: openingIcon(o.type), tint: openingTint(o.type))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(openingName(o))
                                    .font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                                Text("en \(o.hostSurfaceId)")
                                    .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                            }
                            Spacer(minLength: Space.sm)
                            Text(UnitFormatter.dimensions(widthM: o.widthM, heightM: o.heightM,
                                                          unit: app.displayUnit))
                                .font(AppFont.metric).foregroundStyle(AppColor.textPrimary)
                        }
                    }
                    .staggeredAppear(index: index)
                }
            }
        }
    }

    private func openingIcon(_ t: OpeningType) -> String {
        switch t {
        case .window: return "window.vertical.closed"
        case .door: return "door.left.hand.closed"
        case .opening: return "rectangle.portrait.badge.minus"
        }
    }

    private func openingTint(_ t: OpeningType) -> Color {
        switch t {
        case .window: return ScanType.wall.tint
        case .door: return ScanType.free.tint
        case .opening: return AppColor.accent
        }
    }

    private func openingName(_ o: Opening) -> String {
        let kind: String
        switch o.type {
        case .window: kind = "Ventana"
        case .door: kind = "Puerta"
        case .opening: kind = "Abertura"
        }
        return "\(kind) · \(o.id)"
    }

    private var measurementsSection: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SectionHeader(title: "Medidas de control")
            if model.measurements.controls.isEmpty {
                Card {
                    Text("Sin medidas de control. Agregá una para verificar la escala con cinta o láser.")
                        .font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
                }
            }
            ForEach(model.measurements.controls) { control in
                Card { ControlRow(control: control) }
            }
            SecondaryButton(title: "Añadir medida manual", systemImage: "plus") {
                showingAddControl = true
            }
        }
    }

    private func surfaceName(_ s: Surface) -> String {
        switch s.id {
        case "wall_main": return "Pared principal"
        case "wall_second": return "Segunda pared"
        case "floor": return "Piso"
        case "ceiling": return "Techo"
        default: return s.id
        }
    }
    private func surfaceIcon(_ s: Surface) -> String {
        switch s.type {
        case .wall: return "rectangle.portrait"
        case .floor: return "square.split.bottomrightquarter"
        case .ceiling: return "square.split.1x2"
        case .surface: return "square"
        }
    }
    private func surfaceKind(_ s: Surface) -> String {
        switch s.type {
        case .wall: return "Pared"
        case .floor: return "Piso"
        case .ceiling: return "Techo"
        case .surface: return "Superficie"
        }
    }
}

private struct ControlRow: View {
    let control: ControlMeasurement

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                Text(control.label).font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
                Spacer()
                statusBadge
            }
            HStack(spacing: Space.lg) {
                metric("Capturado", control.capturedM)
                if let real = control.realM { metric("Real", real) }
            }
            if let pct = control.percentError, let abs = control.absoluteErrorM {
                Text(String(format: "Δ %.3f m · %.2f%%", abs, pct))
                    .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    private func metric(_ name: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
            Text(String(format: "%.3f m", value)).font(AppFont.metric)
                .foregroundStyle(AppColor.textPrimary)
        }
    }

    @ViewBuilder private var statusBadge: some View {
        switch control.verificationStatus {
        case .verified: StatusPill(text: "OK", tone: .success, systemImage: "checkmark.seal.fill")
        case .failed: StatusPill(text: "Revisar", tone: .warning, systemImage: "exclamationmark.triangle.fill")
        case .pending: StatusPill(text: "Pendiente", tone: .neutral, systemImage: "clock")
        }
    }
}

/// Add a manual control: captured value plus optional real (tape/laser) value.
private struct AddControlSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: (String, Double, Double?) -> Void

    @State private var label = ""
    @State private var capturedText = ""
    @State private var realText = ""

    private var captured: Double? { Double(capturedText.replacingOccurrences(of: ",", with: ".")) }
    private var real: Double? { Double(realText.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Etiqueta") {
                    TextField("Ej. Alto pared", text: $label)
                }
                Section("Medida capturada (m)") {
                    TextField("2.740", text: $capturedText).keyboardType(.decimalPad)
                }
                Section("Medida real con cinta/láser (m, opcional)") {
                    TextField("2.750", text: $realText).keyboardType(.decimalPad)
                }
                if let c = captured, let r = real, r != 0 {
                    Section("Verificación") {
                        LabeledContent("Error absoluto",
                                       value: String(format: "%.3f m", MeasurementEngine.absoluteError(captured: c, real: r)))
                        LabeledContent("Error porcentual",
                                       value: String(format: "%.2f%%", MeasurementEngine.percentError(captured: c, real: r)))
                    }
                }
            }
            .navigationTitle("Medida manual")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Añadir") {
                        if let c = captured { onAdd(label, c, real); dismiss() }
                    }
                    .disabled(captured == nil)
                }
            }
        }
    }
}

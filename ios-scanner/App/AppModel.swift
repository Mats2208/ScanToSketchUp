import Foundation
import Observation

/// Root observable state for the vertical slice: the local project list plus the
/// device capability read-out. No ARKit session yet — that arrives in Phase 2.
@MainActor
@Observable
public final class AppModel {

    public enum Tab: Hashable { case home, library, cloud, profile }
    /// The selected root tab (also settable programmatically, e.g. "go sign in").
    public var selectedTab: Tab = .home

    public var projects: [ScanProject] = []
    public let capabilities: DeviceCapabilityService.Capabilities

    /// Cloud session + upload (`POST /v1/upload`). Restores any saved session on launch.
    public let cloud = CloudService()

    /// Drives the onboarding cover. Shown automatically on first run, and re-openable
    /// from the help button.
    public var showOnboarding = false

    /// UI preferences (presentation only; internal geometry stays in meters).
    public var displayUnit: DisplayUnit {
        didSet { defaults.set(displayUnit.rawValue, forKey: unitKey) }
    }
    /// Acceptance tolerance for a control measurement, as a fraction (0.01 = 1%).
    public var toleranceFraction: Double {
        didSet { defaults.set(toleranceFraction, forKey: toleranceKey) }
    }

    /// Debug: when on, the Export screen offers a raw dense LiDAR mesh (.ply) export.
    public var exportRawMesh: Bool {
        didSet { defaults.set(exportRawMesh, forKey: rawMeshKey) }
    }

    private let store: ProjectStore
    private let defaults = UserDefaults.standard
    private let onboardedKey = "hasOnboarded"
    private let unitKey = "displayUnit"
    private let toleranceKey = "toleranceFraction"
    private let rawMeshKey = "exportRawMesh"

    public init(store: ProjectStore = ProjectStore()) {
        self.store = store
        self.capabilities = DeviceCapabilityService().capabilities()
        self.projects = store.load()
        let defaults = UserDefaults.standard
        self.showOnboarding = !defaults.bool(forKey: onboardedKey)
        self.displayUnit = DisplayUnit(rawValue: defaults.string(forKey: unitKey) ?? "") ?? .meters
        let t = defaults.double(forKey: toleranceKey)
        self.toleranceFraction = t > 0 ? t : MeasurementEngine.defaultToleranceFraction
        self.exportRawMesh = defaults.bool(forKey: rawMeshKey)
    }

    public func requestOnboarding() { showOnboarding = true }

    public func completeOnboarding() {
        defaults.set(true, forKey: onboardedKey)
        showOnboarding = false
    }

    public func createProject(name: String, engine: ScanEngine) -> ScanProject {
        let project = ScanProject(name: name.isEmpty ? "Nuevo escaneo" : name,
                                  scanType: engine.defaultScanType, engine: engine)
        projects = store.add(project)
        return project
    }

    public func delete(_ project: ScanProject) {
        // Also drop the local preview USDZ so it doesn't linger after the project is gone.
        if let filename = project.previewModelFilename { store.deletePreviewModel(filename: filename) }
        projects = store.delete(project)
    }

    /// Hide a project from Inicio's "Recientes" (it stays in the Biblioteca).
    public func hideFromRecents(_ project: ScanProject) {
        guard var p = projects.first(where: { $0.id == project.id }) else { return }
        p.hiddenFromRecents = true
        projects = store.update(p)
    }

    // MARK: - Preview model (RoomPlan USDZ, local preview only)

    /// Adopts RoomPlan's exported USDZ into the store and stamps the project so the 3D
    /// preview can show the polished parametric model instead of flat quads.
    public func attachPreviewModel(from tempURL: URL, to project: ScanProject) {
        guard let filename = store.savePreviewModel(from: tempURL, for: project.id),
              var p = projects.first(where: { $0.id == project.id }) else { return }
        p.previewModelFilename = filename
        projects = store.update(p)
    }

    /// Local URL of the project's preview USDZ, if it has one.
    public func previewModelURL(for project: ScanProject) -> URL? {
        guard let filename = projects.first(where: { $0.id == project.id })?.previewModelFilename
            ?? project.previewModelFilename else { return nil }
        return store.previewModelURL(filename: filename)
    }

    public func rename(_ project: ScanProject, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var p = projects.first(where: { $0.id == project.id }) else { return }
        p.name = trimmed
        p.updatedAt = Date()
        projects = store.update(p)
    }

    // MARK: - Persisted scans (scene + measurements per project)

    public func loadScan(for project: ScanProject) -> SavedScan? {
        store.loadScan(for: project.id)
    }

    /// Restores a scan downloaded from the cloud as a local project, so it opens,
    /// shares and exports like any on-device scan. Reuses the existing project when
    /// the id is already known (re-download), otherwise creates one with the scan's
    /// own cloud id — keeping the id ↔ cloud correlation the library relies on.
    @discardableResult
    public func adoptDownloadedScan(_ saved: SavedScan, id: UUID, name: String,
                                    createdAt: Date?, objectModelUSDZ: Data? = nil) -> ScanProject {
        let now = Date()
        // ponytail: the manifest doesn't carry scanType/engine — default to the
        // RoomPlan room profile; add a manifest field if it ever matters.
        var p = projects.first(where: { $0.id == id })
            ?? ScanProject(id: id, name: name, scanType: .corner,
                           createdAt: createdAt ?? now, engine: .roomPlan)
        store.saveScan(saved, for: id)
        // CP-0004: restore the polished 3D preview when the package shipped its USDZ
        // (kept only if it lands; an existing local preview is left alone otherwise).
        if let usdz = objectModelUSDZ {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(id.uuidString)-download.usdz")
            if (try? usdz.write(to: tmp, options: .atomic)) != nil,
               let filename = store.savePreviewModel(from: tmp, for: id) {
                p.previewModelFilename = filename
            }
        }
        p.scannedAt = now
        p.updatedAt = now
        projects = projects.contains(where: { $0.id == id }) ? store.update(p) : store.add(p)
        return p
    }

    /// Persist a scan and stamp the project as scanned.
    public func saveScan(_ scan: SavedScan, for project: ScanProject) {
        store.saveScan(scan, for: project.id)
        guard var p = projects.first(where: { $0.id == project.id }) else { return }
        let now = Date()
        p.scannedAt = now
        p.updatedAt = now
        projects = store.update(p)
    }
}

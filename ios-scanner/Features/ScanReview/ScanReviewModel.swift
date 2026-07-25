import Foundation
import Observation

/// Holds the (synthetic, for Phase 1) scene and control measurements for a project
/// and derives the primary dimensions shown in review. In Phase 2 the scene comes
/// from `SurfaceBuilder` instead of `SyntheticScene`.
@MainActor
@Observable
final class ScanReviewModel {
    let project: ScanProject
    var scene: Scene
    var measurements: Measurements

    /// `scene == nil` uses the synthetic demo scene (no-LiDAR / simulator). A real
    /// scanned scene from `SurfaceBuilder` is injected via `scene:` or `replaceScene`.
    private(set) var isSynthetic: Bool

    init(project: ScanProject, scene: Scene? = nil) {
        self.project = project
        self.scene = scene ?? SyntheticScene.wallCorner()
        // Only the demo scene ships the example control measurement; a real scan
        // starts with no controls (the user adds real tape/laser measurements).
        self.measurements = scene == nil ? SyntheticScene.defaultMeasurements()
                                         : Measurements(controls: [])
        self.isSynthetic = (scene == nil)
    }

    /// Raw accumulated LiDAR mesh from the last scan (for optional raw export / debug).
    var rawMesh: MeshSample?

    func replaceScene(_ scene: Scene, raw: MeshSample? = nil) {
        self.scene = scene
        self.rawMesh = raw
        self.isSynthetic = false
        // Clear the synthetic demo measurement — it doesn't correspond to real geometry.
        self.measurements = Measurements(controls: [])
    }

    /// Load a previously persisted scan (scene + measurements) — replaces the synthetic
    /// demo so a reopened project shows the real capture.
    func applySaved(_ saved: SavedScan) {
        self.scene = saved.scene
        self.measurements = saved.measurements
        self.isSynthetic = false
    }

    struct PrimaryDimension: Identifiable {
        let id: String
        let label: String
        let value: String
    }

    var primaryDimensions: [PrimaryDimension] {
        scene.surfaces.map { s in
            PrimaryDimension(
                id: s.id,
                label: "\(s.type.rawValue.capitalized) · \(s.id)",
                value: String(format: "%.2f × %.2f m", s.widthM, s.heightM))
        }
    }

    /// Add a manual control measurement (captured vs real). Error is computed
    /// deterministically; scale is never corrected here.
    func addControl(label: String, captured: Double, real: Double?,
                    toleranceFraction: Double = MeasurementEngine.defaultToleranceFraction) {
        var control = ControlMeasurement(
            id: "ctrl_\(measurements.controls.count + 1)",
            label: label.isEmpty ? "Medida manual" : label,
            capturedM: captured)
        if let real {
            control = MeasurementEngine.applyReal(control, real: real,
                                                  toleranceFraction: toleranceFraction)
        }
        measurements.controls.append(control)
    }

    func makeManifest() -> Manifest {
        Manifest(
            scanId: project.id.uuidString,
            projectName: project.name,
            createdAt: ISO8601DateFormatter().string(from: project.createdAt),
            status: "complete")
    }

    /// `objectModelUSDZ`: the project's local preview USDZ (RoomPlan export), shipped
    /// as the optional `object_model.usdz` member (CP-0004, 0.1.3). The view passes it
    /// in because the model doesn't hold AppModel/the store.
    func makeBuilder(objectModelUSDZ: Data? = nil) -> ScanPackageBuilder {
        ScanPackageBuilder(
            manifest: makeManifest(),
            scene: scene,
            measurements: measurements,
            previewPNG: PreviewImage.placeholderPNG(title: project.name),
            objectModelUSDZ: objectModelUSDZ)
    }
}

import Foundation
import Observation
import os

/// Drives the scanning screen: wraps `ARSessionController`, exposes contextual
/// guidance, coverage text, and produces the normalized `Scene` on finish.
@MainActor
@Observable
final class ScannerModel {
    let controller = ARSessionController()

    struct GuidanceStep: Identifiable {
        let id: Int
        let text: String
    }

    /// The per-type capture flow (steps, coverage target, detector tuning).
    private let flow: ScanFlowProfile

    init(scanType: ScanType = .free) {
        self.flow = ScanFlowProfile.profile(for: scanType)
    }

    var steps: [GuidanceStep] { flow.steps }

    var isSupported: Bool { controller.isSupported }
    var trackingMessage: String { controller.trackingState.message }
    var meshAnchorCount: Int { controller.meshAnchorCount }

    var trackingTone: AppColor.Tone {
        switch controller.trackingState {
        case .normal: return .success
        case .limited, .interrupted: return .warning
        case .notAvailable: return .danger
        case .initializing: return .neutral
        }
    }

    /// Target scanned surface area (m²) that counts as "enough" for this scan type.
    private var targetAreaM2: Double { flow.targetAreaM2 }

    var coverageText: String {
        String(format: "%.1f m² escaneados", controller.coverageAreaM2)
    }

    /// Monotonic 0–1 progress toward a good local-section scan. Based on accumulated
    /// scanned area (never resets when ARKit recycles anchors).
    var coverageProgress: Double {
        min(1.0, controller.coverageAreaM2 / targetAreaM2)
    }

    var currentStepIndex: Int {
        min(steps.count - 1, Int(coverageProgress * Double(steps.count)))
    }

    enum Phase { case scanning, processing }
    private(set) var phase: Phase = .scanning

    func start() {
        phase = .scanning
        controller.start()
    }
    func stop() { controller.stop() }

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app.scantosketchup",
                                    category: "scan-pipeline")
    private static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "app.scantosketchup",
                                                 category: "scan-pipeline")

    /// Stop scanning and build the normalized scene. The mesh snapshot happens on the
    /// main actor (reads the AR frame); detection runs OFF the main thread so the UI
    /// stays responsive and shows a "processing" state instead of hanging. The raw
    /// sample is voxel-decimated first so a 100m²+ walk can't blow the latency.
    /// Returns the detected scene plus the RAW (undecimated) accumulated mesh for
    /// optional raw export / debugging. `scene` is nil if there isn't enough geometry.
    func finish() async -> (scene: Scene?, raw: MeshSample) {
        phase = .processing
        controller.stop()
        let sample = controller.snapshotSample()
        let tolerances = flow.detectorTolerances
        let scene = await Task.detached(priority: .userInitiated) {
            let signposter = Self.signposter
            let total = signposter.beginInterval("finish")
            defer { signposter.endInterval("finish", total) }

            let clock = ContinuousClock()
            let t0 = clock.now

            let decimateSpan = signposter.beginInterval("decimate")
            let decimated = MeshDecimator().decimate(sample)
            signposter.endInterval("decimate", decimateSpan)
            let t1 = clock.now

            let detectSpan = signposter.beginInterval("detect")
            let result = PlaneDetector(tolerances: tolerances).detect(decimated)
            signposter.endInterval("detect", detectSpan)
            let t2 = clock.now

            let buildSpan = signposter.beginInterval("build")
            let scene = try? SurfaceBuilder().build(from: result, up: decimated.up)
            signposter.endInterval("build", buildSpan)
            let t3 = clock.now

            Self.log.info("""
                scan finish: faces \(sample.faces.count) → \(decimated.faces.count), \
                decimate \(t0.duration(to: t1).description), \
                detect \(t1.duration(to: t2).description), \
                build \(t2.duration(to: t3).description)
                """)
            return scene
        }.value
        phase = .scanning
        return (scene, sample)
    }
}

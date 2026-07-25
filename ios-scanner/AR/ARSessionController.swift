import Foundation
import Observation
#if canImport(ARKit)
import ARKit
#endif

/// Owns the ARKit session for scanning: world tracking + scene reconstruction.
/// Accumulates the reconstructed mesh **persistently** (keyed by anchor id) so the
/// scan survives ARKit recycling/culling far anchors — the on-screen coverage never
/// collapses to 0, and `finish()` keeps everything you scanned even if ARKit dropped
/// distant chunks. Publishes tracking state, scanned area and anchor count.
///
/// Gated by `DeviceCapabilityService`. Heavy geometry lives in `Geometry/`.
@MainActor
@Observable
public final class ARSessionController: NSObject {

    public enum TrackingState: Equatable {
        case initializing
        case limited(String)
        case normal
        case notAvailable
        case interrupted

        public var message: String {
            switch self {
            case .initializing: return "Inicializando…"
            case .limited(let why): return "Seguimiento limitado: \(why)"
            case .normal: return "Seguimiento correcto"
            case .notAvailable: return "Sin seguimiento"
            case .interrupted: return "Sesión interrumpida"
            }
        }
    }

    public private(set) var trackingState: TrackingState = .initializing
    public private(set) var meshAnchorCount: Int = 0
    /// Accumulated scanned surface area in m² (monotonic; never drops from culling).
    public private(set) var coverageAreaM2: Double = 0
    public private(set) var isRunning = false

    #if canImport(ARKit)
    public let session = ARSession()
    private let collector = MeshCollector()

    // Persistent accumulation across the whole scan.
    private var faceStore: [UUID: [MeshFace]] = [:]
    private var areaStore: [UUID: Double] = [:]

    public override init() {
        super.init()
        session.delegate = self
    }

    public var isSupported: Bool {
        DeviceCapabilityService().capabilities().isScanningSupported
    }

    public func start() {
        guard isSupported else {
            trackingState = .notAvailable
            return
        }
        // Fresh accumulation each run.
        faceStore.removeAll()
        areaStore.removeAll()
        coverageAreaM2 = 0
        meshAnchorCount = 0

        let config = ARWorldTrackingConfiguration()
        // Per-face classification (window/door/table/seat) now feeds the detector:
        // it lets openings read as holes and keeps furniture out of wall planes.
        // Falls back to plain mesh on hardware that doesn't support it.
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else {
            config.sceneReconstruction = .mesh
        }
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .none
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
    }

    public func stop() {
        session.pause()
        isRunning = false
    }

    /// The accumulated scan as a framework-free `MeshSample` (ARKit world is Y-up).
    /// Uses the persistent store, not just the current frame, so nothing is lost.
    public func snapshotSample() -> MeshSample {
        let faces = faceStore.values.flatMap { $0 }
        return MeshSample(faces: faces, up: Vector3(0, 1, 0))
    }

    // MARK: - Accumulation

    private func ingest(_ anchors: [ARAnchor]) {
        for case let mesh as ARMeshAnchor in anchors {
            let faces = collector.faces(from: mesh)
            let area = faces.reduce(0) { $0 + $1.area }
            let id = mesh.identifier
            coverageAreaM2 += area - (areaStore[id] ?? 0)   // running delta
            areaStore[id] = area
            faceStore[id] = faces
        }
        meshAnchorCount = faceStore.count
        if coverageAreaM2 < 0 { coverageAreaM2 = 0 }
    }
    #else
    public override init() { super.init() }
    public var isSupported: Bool { false }
    public func start() { trackingState = .notAvailable }
    public func stop() {}
    public func snapshotSample() -> MeshSample { MeshSample(faces: []) }
    #endif
}

#if canImport(ARKit)
extension ARSessionController: ARSessionDelegate {
    public func session(_ session: ARSession, didUpdate frame: ARFrame) {
        switch frame.camera.trackingState {
        case .normal: trackingState = .normal
        case .notAvailable: trackingState = .notAvailable
        case .limited(let reason):
            let why: String
            switch reason {
            case .initializing: why = "inicializando"
            case .excessiveMotion: why = "movimiento excesivo"
            case .insufficientFeatures: why = "pocos detalles"
            case .relocalizing: why = "relocalizando"
            @unknown default: why = "desconocido"
            }
            trackingState = .limited(why)
        }
    }

    public func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        ingest(anchors)
    }

    public func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        ingest(anchors)
    }

    public func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        // Intentionally keep accumulated geometry when ARKit culls far anchors, so the
        // scan and coverage don't reset. (Memory is bounded for a local-section scan.)
    }

    public func sessionWasInterrupted(_ session: ARSession) {
        trackingState = .interrupted
    }

    public func sessionInterruptionEnded(_ session: ARSession) {
        // Do NOT resetTracking: that would wipe the mesh. Let ARKit relocalize and keep
        // the accumulated store.
        trackingState = .initializing
    }

    public func session(_ session: ARSession, didFailWithError error: Error) {
        trackingState = .notAvailable
    }
}
#endif

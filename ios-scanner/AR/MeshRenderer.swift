import SwiftUI
#if canImport(ARKit) && canImport(RealityKit)
import ARKit
import RealityKit

/// SwiftUI wrapper around a RealityKit `ARView` that paints the reconstructed LiDAR
/// mesh as a translucent white skin over the camera feed — Canvas-style coverage
/// feedback: whatever is painted is captured, whatever still shows raw camera isn't.
/// The session itself is owned by `ARSessionController`; this view only renders.
public struct ARMeshView: UIViewRepresentable {
    public let controller: ARSessionController

    public init(controller: ARSessionController) {
        self.controller = controller
    }

    public func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero)
        // Reuse the controller's session so tracking/mesh state stays in one place.
        arView.session = controller.session
        arView.automaticallyConfigureSession = false

        let root = AnchorEntity(world: .zero)
        arView.scene.addAnchor(root)
        context.coordinator.attach(arView: arView, root: root)
        return arView
    }

    public func updateUIView(_ uiView: ARView, context: Context) {}

    public func makeCoordinator() -> CoveragePainter { CoveragePainter() }

    public static func dismantleUIView(_ uiView: ARView, coordinator: CoveragePainter) {
        coordinator.stop()
    }
}

/// Polls the AR session's mesh anchors and keeps one white translucent `ModelEntity`
/// per anchor, rebuilding only anchors whose geometry grew — cheap enough to run on
/// a timer without hitching the camera feed.
@MainActor
public final class CoveragePainter {
    private weak var arView: ARView?
    private weak var root: AnchorEntity?
    private var timer: Timer?
    /// anchor id → (entity, last seen face count)
    private var entities: [UUID: (entity: ModelEntity, faceCount: Int)] = [:]
    /// Max anchors rebuilt per tick, so a big sweep amortizes instead of hitching.
    private let rebuildBudget = 6
    private let tickInterval: TimeInterval = 0.3

    func attach(arView: ARView, root: AnchorEntity) {
        self.arView = arView
        self.root = root
        let timer = Timer(timeInterval: tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        entities.removeAll()
    }

    private func tick() {
        guard let root, let frame = arView?.session.currentFrame else { return }
        let meshAnchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        var seen = Set<UUID>()
        var rebuilt = 0

        for anchor in meshAnchors {
            seen.insert(anchor.identifier)
            let faceCount = anchor.geometry.faces.count
            if let existing = entities[anchor.identifier] {
                // Anchor moved (drift correction) — retransform is free.
                existing.entity.transform = Transform(matrix: anchor.transform)
                // Geometry changed — rebuild within budget.
                if existing.faceCount != faceCount, rebuilt < rebuildBudget,
                   let mesh = Self.meshResource(from: anchor) {
                    existing.entity.model?.mesh = mesh
                    entities[anchor.identifier] = (existing.entity, faceCount)
                    rebuilt += 1
                }
            } else if rebuilt < rebuildBudget {
                guard let mesh = Self.meshResource(from: anchor) else { continue }
                let entity = ModelEntity(mesh: mesh, materials: [Self.coverageMaterial()])
                entity.transform = Transform(matrix: anchor.transform)
                root.addChild(entity)
                entities[anchor.identifier] = (entity, faceCount)
                rebuilt += 1
            }
        }

        // ARKit culled the anchor: keep session data (the controller accumulates), but
        // drop the visual so it doesn't float detached after big relocalizations.
        for (id, pair) in entities where !seen.contains(id) {
            pair.entity.removeFromParent()
            entities.removeValue(forKey: id)
        }
    }

    private static func coverageMaterial() -> UnlitMaterial {
        var material = UnlitMaterial(color: .white)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.42))
        return material
    }

    /// Builds a RealityKit mesh from the anchor's buffers (anchor-local coordinates —
    /// the entity's transform places it in the world).
    private static func meshResource(from anchor: ARMeshAnchor) -> MeshResource? {
        let geometry = anchor.geometry
        let vertices = geometry.vertices
        let faces = geometry.faces

        var positions = [SIMD3<Float>]()
        positions.reserveCapacity(vertices.count)
        let vBase = vertices.buffer.contents().advanced(by: vertices.offset)
        for i in 0..<vertices.count {
            let p = vBase.advanced(by: vertices.stride * i)
                .assumingMemoryBound(to: (Float, Float, Float).self).pointee
            positions.append(SIMD3<Float>(p.0, p.1, p.2))
        }

        var indices = [UInt32]()
        indices.reserveCapacity(faces.count * 3)
        let iBase = faces.buffer.contents()
        let bytesPerIndex = faces.bytesPerIndex
        for i in 0..<(faces.count * faces.indexCountPerPrimitive) {
            let ptr = iBase.advanced(by: i * bytesPerIndex)
            if bytesPerIndex == 2 {
                indices.append(UInt32(ptr.assumingMemoryBound(to: UInt16.self).pointee))
            } else {
                indices.append(ptr.assumingMemoryBound(to: UInt32.self).pointee)
            }
        }

        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffer(positions)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}
#else
/// Placeholder when ARKit/RealityKit are unavailable (e.g. macOS previews).
public struct ARMeshView: View {
    public let controller: ARSessionController
    public init(controller: ARSessionController) { self.controller = controller }
    public var body: some View {
        ZStack {
            Color.black
            Text("Vista AR no disponible en este entorno")
                .foregroundStyle(.white).multilineTextAlignment(.center).padding()
        }
    }
}
#endif

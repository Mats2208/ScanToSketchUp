import Foundation
#if canImport(ARKit)
import ARKit
import simd

/// Converts `ARMeshAnchor` geometry into framework-free `MeshFace`s in world
/// coordinates, so the deterministic `PlaneDetector`/`SurfaceBuilder` never touch
/// ARKit. This is the ONLY place that reads ARKit mesh buffers.
public struct MeshCollector {

    public init() {}

    /// Aggregate every mesh anchor into a single `MeshSample` (ARKit world is Y-up).
    public func sample(from anchors: [ARMeshAnchor]) -> MeshSample {
        var faces: [MeshFace] = []
        for anchor in anchors {
            faces.append(contentsOf: self.faces(from: anchor))
        }
        return MeshSample(faces: faces, up: Vector3(0, 1, 0))
    }

    public func faces(from anchor: ARMeshAnchor) -> [MeshFace] {
        let geometry = anchor.geometry
        let transform = anchor.transform
        let vertexSource = geometry.vertices
        let faceElement = geometry.faces
        let classification = geometry.classification

        var out: [MeshFace] = []
        out.reserveCapacity(faceElement.count)

        for f in 0..<faceElement.count {
            let idx = faceIndices(faceElement, faceIndex: f)
            let a = worldVertex(vertexSource, index: idx.0, transform: transform)
            let b = worldVertex(vertexSource, index: idx.1, transform: transform)
            let c = worldVertex(vertexSource, index: idx.2, transform: transform)

            let ab = b - a, ac = c - a
            let crossV = ab.cross(ac)
            let area = crossV.length * 0.5
            guard area > 1e-9 else { continue }
            let normal = crossV.normalized()
            let centroid = (a + b + c) * (1.0 / 3.0)

            var klass: UInt8?
            if let classification {
                klass = classificationValue(classification, faceIndex: f)
            }
            out.append(MeshFace(centroid: centroid, normal: normal, area: area,
                                corners: [a, b, c], classification: klass))
        }
        return out
    }

    // MARK: - Buffer reading

    private func worldVertex(_ source: ARGeometrySource, index: Int,
                             transform: simd_float4x4) -> Vector3 {
        let stride = source.stride
        let offset = source.offset
        let base = source.buffer.contents().advanced(by: offset + stride * index)
        let p = base.assumingMemoryBound(to: (Float, Float, Float).self).pointee
        let world = transform * SIMD4<Float>(p.0, p.1, p.2, 1)
        return Vector3(Double(world.x), Double(world.y), Double(world.z))
    }

    private func faceIndices(_ element: ARGeometryElement, faceIndex: Int) -> (Int, Int, Int) {
        let ipp = element.indexCountPerPrimitive        // 3 for triangles
        let bytes = element.bytesPerIndex
        let base = element.buffer.contents()
        func read(_ k: Int) -> Int {
            let ptr = base.advanced(by: (faceIndex * ipp + k) * bytes)
            if bytes == 2 {
                return Int(ptr.assumingMemoryBound(to: UInt16.self).pointee)
            }
            return Int(ptr.assumingMemoryBound(to: UInt32.self).pointee)
        }
        return (read(0), read(1), read(2))
    }

    private func classificationValue(_ source: ARGeometrySource, faceIndex: Int) -> UInt8 {
        let ptr = source.buffer.contents().advanced(by: source.offset + source.stride * faceIndex)
        return ptr.assumingMemoryBound(to: UInt8.self).pointee
    }
}
#endif

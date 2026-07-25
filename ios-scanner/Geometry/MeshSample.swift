import Foundation

/// A single reconstructed triangle, reduced to what plane detection needs:
/// its centroid, unit normal and area, plus optional ARKit classification.
/// Framework-free (no ARKit) so detection is testable without an ARSession.
public struct MeshFace: Equatable, Sendable {
    public var centroid: Vector3
    public var normal: Vector3
    public var area: Double
    /// The triangle's three corners (world coords), used for exact plane extents.
    public var corners: [Vector3]
    public var classification: UInt8?

    public init(centroid: Vector3, normal: Vector3, area: Double,
                corners: [Vector3] = [], classification: UInt8? = nil) {
        self.centroid = centroid
        self.normal = normal
        self.area = area
        self.corners = corners
        self.classification = classification
    }
}

/// An aggregated mesh sample in world coordinates (ARKit world is Y-up), plus the
/// gravity-derived up direction. `MeshCollector` fills this from `ARMeshAnchor`s;
/// tests fill it synthetically.
public struct MeshSample: Sendable {
    public var faces: [MeshFace]
    public var up: Vector3

    public init(faces: [MeshFace], up: Vector3 = Vector3(0, 1, 0)) {
        self.faces = faces
        self.up = up.normalized()
    }

    /// Build faces from raw triangles (vertices + index triples).
    public static func fromTriangles(vertices: [Vector3],
                                     triangles: [(Int, Int, Int)],
                                     classifications: [UInt8]? = nil,
                                     up: Vector3 = Vector3(0, 1, 0)) -> MeshSample {
        var faces: [MeshFace] = []
        faces.reserveCapacity(triangles.count)
        for (i, tri) in triangles.enumerated() {
            let a = vertices[tri.0], b = vertices[tri.1], c = vertices[tri.2]
            let cross = (b - a).cross(c - a)
            let area = cross.length * 0.5
            guard area > 1e-9 else { continue }
            let normal = cross.normalized()
            let centroid = (a + b + c) * (1.0 / 3.0)
            faces.append(MeshFace(centroid: centroid, normal: normal, area: area,
                                  corners: [a, b, c], classification: classifications?[i]))
        }
        return MeshSample(faces: faces, up: up)
    }
}

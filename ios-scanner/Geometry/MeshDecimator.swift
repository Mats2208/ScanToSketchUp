import Foundation

/// Caps the face count of a `MeshSample` before plane detection so a long walk
/// (100m²+ of accumulated LiDAR) can't blow the processing time. Voxel-bucket
/// decimation: faces are grouped by the voxel their centroid falls in and each
/// voxel keeps its LARGEST face as the representative — with the area of every
/// discarded face **added onto it**, so the aggregate statistics PlaneDetector
/// relies on (total area per cluster, `minWallArea`, `furnitureVoteFraction`,
/// coverage) are preserved. If one pass isn't enough, the voxel grows and the
/// pass repeats (adaptive), never shrinking below `minVoxelM` — the occupancy
/// grid in `OpeningDetector` works at 5cm and coarser decimation would punch
/// false holes into scanned walls.
public struct MeshDecimator {

    /// Face budget after decimation. ~75k faces keeps detect+build comfortably
    /// interactive while being far denser than any single-room scan needs.
    public var targetFaceCount: Int = 75_000
    /// First-pass voxel size (m).
    public var initialVoxelM: Double = 0.05
    /// Never decimate coarser than this (protects OpeningDetector's 5cm grid…
    /// one representative per 5cm voxel still marks every occupancy cell).
    public var minVoxelM: Double = 0.05
    /// Adaptive growth factor between passes.
    public var voxelGrowth: Double = 1.5
    /// Give up growing beyond this voxel size (m) — at 40cm a scan that still
    /// exceeds the budget is pathological and detection quality matters more
    /// than latency.
    public var maxVoxelM: Double = 0.40

    public init() {}

    public func decimate(_ sample: MeshSample) -> MeshSample {
        guard sample.faces.count > targetFaceCount else { return sample }

        var voxel = max(initialVoxelM, minVoxelM)
        var faces = sample.faces
        while faces.count > targetFaceCount {
            faces = decimateOnce(faces, voxel: voxel)
            if voxel >= maxVoxelM { break }
            voxel = min(voxel * voxelGrowth, maxVoxelM)
        }
        return MeshSample(faces: faces, up: sample.up)
    }

    /// One decimation pass. Buckets by (voxel, orientation octant, classification
    /// group) — orientation matters because a voxel at a wall/floor junction holds
    /// faces of BOTH planes, and merging their areas into one representative would
    /// leak wall area into the floor cluster (or vice versa). Classification is
    /// kept separate so window/door evidence never dissolves into plain wall.
    private func decimateOnce(_ faces: [MeshFace], voxel: Double) -> [MeshFace] {
        struct Key: Hashable {
            let x: Int, y: Int, z: Int
            let orientation: Int
            let classGroup: UInt8
        }

        func orientationBucket(_ n: Vector3) -> Int {
            // 6 dominant-axis buckets (±X, ±Y, ±Z) — enough to keep the major
            // planes apart without exploding bucket count.
            let ax = abs(n.x), ay = abs(n.y), az = abs(n.z)
            if ax >= ay && ax >= az { return n.x >= 0 ? 0 : 1 }
            if ay >= ax && ay >= az { return n.y >= 0 ? 2 : 3 }
            return n.z >= 0 ? 4 : 5
        }

        func classGroup(_ c: UInt8?) -> UInt8 {
            guard let c, let k = FaceClass(rawValue: c) else { return 0 }
            if k.isOpening { return 1 }
            if k.isFurniture { return 2 }
            return 0
        }

        var best: [Key: MeshFace] = [:]
        var extraArea: [Key: Double] = [:]
        best.reserveCapacity(faces.count / 2)

        for f in faces {
            let key = Key(x: Int((f.centroid.x / voxel).rounded(.down)),
                          y: Int((f.centroid.y / voxel).rounded(.down)),
                          z: Int((f.centroid.z / voxel).rounded(.down)),
                          orientation: orientationBucket(f.normal),
                          classGroup: classGroup(f.classification))
            if let current = best[key] {
                if f.area > current.area {
                    extraArea[key, default: 0] += current.area
                    best[key] = f
                } else {
                    extraArea[key, default: 0] += f.area
                }
            } else {
                best[key] = f
            }
        }

        return best.map { key, face in
            var f = face
            f.area += extraArea[key] ?? 0
            return f
        }
    }
}

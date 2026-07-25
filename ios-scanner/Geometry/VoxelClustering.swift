import Foundation

/// Generic O(n) connected-components clustering over a voxel grid (26-neighborhood
/// union-find). Shared by `PlaneDetector` (spatial connectivity of coplanar patches)
/// and `SurfaceBuilder` (furniture proxy segmentation) so both use the same
/// tested implementation instead of two near-identical copies.
enum VoxelClustering {
    private struct Key: Hashable { let x: Int; let y: Int; let z: Int }

    static func components<T>(_ items: [T], position: (T) -> Vector3, cell: Double) -> [[T]] {
        guard !items.isEmpty else { return [] }
        func key(_ p: Vector3) -> Key {
            Key(x: Int((p.x / cell).rounded(.down)),
                y: Int((p.y / cell).rounded(.down)),
                z: Int((p.z / cell).rounded(.down)))
        }
        var voxel: [Key: [Int]] = [:]
        for (i, it) in items.enumerated() { voxel[key(position(it)), default: []].append(i) }

        var parent: [Key: Key] = [:]
        for k in voxel.keys { parent[k] = k }
        func find(_ x: Key) -> Key {
            var r = x
            while parent[r]! != r { r = parent[r]! }
            var c = x
            while parent[c]! != c { let n = parent[c]!; parent[c] = r; c = n }
            return r
        }
        func union(_ a: Key, _ b: Key) { parent[find(a)] = find(b) }

        let keySet = Set(voxel.keys)
        for k in voxel.keys {
            for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
                if dx == 0 && dy == 0 && dz == 0 { continue }
                let nb = Key(x: k.x + dx, y: k.y + dy, z: k.z + dz)
                if keySet.contains(nb) { union(k, nb) }
            } } }
        }
        var groups: [Key: [T]] = [:]
        for (k, idxs) in voxel {
            let root = find(k)
            groups[root, default: []].append(contentsOf: idxs.map { items[$0] })
        }
        return Array(groups.values)
    }

    /// Two axes spanning the plane perpendicular to `n` (arbitrary but consistent).
    static func perpendicularAxes(to n: Vector3) -> (Vector3, Vector3) {
        let ref = abs(n.dot(.unitX)) < 0.9 ? Vector3.unitX : Vector3.unitY
        let a = n.cross(ref).normalized()
        let b = n.cross(a).normalized()
        return (a, b)
    }
}

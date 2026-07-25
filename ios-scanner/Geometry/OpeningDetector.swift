import Foundation

/// Finds windows/doors in a scanned wall by looking for **holes** in the wall's
/// occupancy: LiDAR gets almost no return from glass, so a window reads as a
/// rectangular void surrounded by scanned wall. Pure geometry over an occupancy
/// grid — no ARKit — with optional ARKit window/door face classification used to
/// raise confidence and rescue holes that touch a border.
///
/// The key discriminator vs. simply-unscanned regions: a real opening is ENCLOSED
/// by scanned wall (left/right/top), while an unscanned patch bleeds off the wall's
/// border. Doors are the exception — they touch the floor by definition, so a hole
/// may touch the BOTTOM border only and still qualify (as a door).
public struct OpeningDetector {

    public struct Params {
        /// Occupancy cell size (m). 5cm resolves window frames without exploding memory.
        public var cellM: Double = 0.05
        /// Minimum opening size (m) on both axes.
        public var minWidthM: Double = 0.35
        public var minHeightM: Double = 0.35
        /// A hole is "rectangular enough" when it fills ≥ this fraction of its bbox.
        public var minRectFill: Double = 0.55
        /// Door: hole's bottom within this height (m) of the wall bottom…
        public var doorSillMaxM: Double = 0.20
        /// …and at least this tall (m).
        public var doorMinHeightM: Double = 1.5
        /// Classified window/door area (m²) inside the hole that counts as evidence.
        public var minClassEvidenceM2: Double = 0.05
        /// Faces within this distance (m) of the wall plane participate in occupancy.
        public var planeDistance: Double = 0.12
        /// A hole covering more than this fraction of the WALL's own area is not an
        /// opening — it means the wall was barely scanned, not that there's a
        /// door-sized (or bigger) hole in it. Real doors/windows are small relative
        /// to their host wall.
        public var maxWallAreaFraction: Double = 0.5
        public init() {}
    }

    /// A detected hole in wall-local (u,v) coordinates, in meters from the wall's
    /// origin corner. The caller maps it back into scene coordinates.
    public struct Hole: Equatable {
        public var uM: Double
        public var vM: Double
        public var widthM: Double
        public var heightM: Double
        public var type: OpeningType
        public var confidence: Double
    }

    public var params: Params
    public init(params: Params = Params()) { self.params = params }

    /// - Parameters:
    ///   - wallFaces: triangles belonging to the wall plane (corners define coverage).
    ///   - openingFaces: window/door-classified triangles anywhere in the sample.
    ///   - origin/uAxis/vAxis/normal: the wall's frame (same space as the faces).
    ///   - widthM/heightM: the wall's extents along u/v.
    public func detect(wallFaces: [MeshFace], openingFaces: [MeshFace],
                       origin: Vector3, uAxis: Vector3, vAxis: Vector3, normal: Vector3,
                       widthM: Double, heightM: Double) -> [Hole] {
        let cell = params.cellM
        let nu = Int((widthM / cell).rounded(.up))
        let nv = Int((heightM / cell).rounded(.up))
        guard nu >= 4, nv >= 4 else { return [] }

        var occupied = [Bool](repeating: false, count: nu * nv)
        var evidence = [Double](repeating: 0, count: nu * nv)
        @inline(__always) func idx(_ u: Int, _ v: Int) -> Int { v * nu + u }

        // Rasterize a triangle's bbox into the grid (fine at 5cm cells: LiDAR
        // triangles are similar scale, so bbox ≈ triangle without scanline cost).
        func mark(_ corners: [Vector3], into grid: inout [Bool]) {
            var uMin = Double.infinity, uMax = -Double.infinity
            var vMin = Double.infinity, vMax = -Double.infinity
            for c in corners {
                let rel = c - origin
                guard abs(rel.dot(normal)) <= params.planeDistance else { return }
                let u = rel.dot(uAxis), v = rel.dot(vAxis)
                uMin = min(uMin, u); uMax = max(uMax, u)
                vMin = min(vMin, v); vMax = max(vMax, v)
            }
            guard uMin < .infinity else { return }
            let u0 = max(0, Int(uMin / cell)), u1 = min(nu - 1, Int(uMax / cell))
            let v0 = max(0, Int(vMin / cell)), v1 = min(nv - 1, Int(vMax / cell))
            guard u0 <= u1, v0 <= v1 else { return }
            for v in v0...v1 { for u in u0...u1 { grid[idx(u, v)] = true } }
        }

        for f in wallFaces where f.corners.count == 3 { mark(f.corners, into: &occupied) }

        // Classified window/door faces near the plane → evidence per cell (area spread
        // over the covered cells).
        var evidenceMask = [Bool](repeating: false, count: nu * nv)
        for f in openingFaces where f.corners.count == 3 {
            var covered = [Bool](repeating: false, count: nu * nv)
            mark(f.corners, into: &covered)
            let n = covered.lazy.filter { $0 }.count
            guard n > 0 else { continue }
            let per = f.area / Double(n)
            for i in 0..<covered.count where covered[i] {
                evidence[i] += per
                evidenceMask[i] = true
            }
        }

        // Flood-fill unoccupied regions (4-connectivity).
        var visited = [Bool](repeating: false, count: nu * nv)
        var holes: [Hole] = []

        for start in 0..<(nu * nv) where !occupied[start] && !visited[start] {
            var queue = [start]
            visited[start] = true
            var cells: [Int] = []
            var touchesLeft = false, touchesRight = false
            var touchesTop = false, touchesBottom = false

            while let cellIdx = queue.popLast() {
                cells.append(cellIdx)
                let u = cellIdx % nu, v = cellIdx / nu
                if u == 0 { touchesLeft = true }
                if u == nu - 1 { touchesRight = true }
                if v == 0 { touchesBottom = true }
                if v == nv - 1 { touchesTop = true }
                for (du, dv) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let uu = u + du, vv = v + dv
                    guard uu >= 0, uu < nu, vv >= 0, vv < nv else { continue }
                    let n = idx(uu, vv)
                    if !occupied[n] && !visited[n] { visited[n] = true; queue.append(n) }
                }
            }

            // Region extents.
            var u0 = Int.max, u1 = Int.min, v0 = Int.max, v1 = Int.min
            for c in cells {
                let u = c % nu, v = c / nu
                u0 = min(u0, u); u1 = max(u1, u); v0 = min(v0, v); v1 = max(v1, v)
            }
            let w = Double(u1 - u0 + 1) * cell
            let h = Double(v1 - v0 + 1) * cell
            guard w >= params.minWidthM, h >= params.minHeightM else { continue }

            let fill = Double(cells.count) / Double((u1 - u0 + 1) * (v1 - v0 + 1))
            guard fill >= params.minRectFill else { continue }

            let classArea = cells.reduce(0.0) { $0 + evidence[$1] }
            let hasEvidence = classArea >= params.minClassEvidenceM2

            // Border rule: enclosed on left/right/top, or rescued by classification.
            let sideBleed = touchesLeft || touchesRight || touchesTop
            if sideBleed && !hasEvidence { continue }

            // A hole that IS the wall means the wall was barely scanned, not that
            // there's a door-sized hole in it. Reject regardless of classification —
            // no window/door is legitimately half a wall.
            let wallArea = Double(nu) * Double(nv) * cell * cell
            if w * h > wallArea * params.maxWallAreaFraction { continue }

            let sillM = Double(v0) * cell
            let isDoor = touchesBottom || sillM <= params.doorSillMaxM
            let type: OpeningType = (isDoor && h >= params.doorMinHeightM) ? .door : .window
            // A door-height hole raised off the floor is a window even if tall.
            let confidence = hasEvidence ? 0.9 : 0.6

            holes.append(Hole(uM: Double(u0) * cell, vM: Double(v0) * cell,
                              widthM: w, heightM: h, type: type, confidence: confidence))
        }

        // Largest first, stable output for ids.
        return holes.sorted { $0.widthM * $0.heightM > $1.widthM * $1.heightM }
    }
}

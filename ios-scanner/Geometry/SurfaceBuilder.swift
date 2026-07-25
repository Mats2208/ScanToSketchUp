import Foundation

/// Turns detected planes (world coords, Y-up) into a normalized `Scene` in the
/// frozen export frame (meters, right-handed, Z-up, X along the main wall, Y
/// outward, origin at the bottom of the wall corner). Pure/deterministic and
/// unit-testable; reuses `CoordinateNormalizer`. Feeds the same `ScanPackageBuilder`
/// as the synthetic slice, so the contract is identical for scanned data.
///
/// Emits **every** detected wall (`wall_main`, `wall_2`, `wall_3`, …), cuts
/// `openings[]` out of each wall via `OpeningDetector` (LiDAR sees glass as a hole),
/// and segments leftover faces into per-object proxies using classification votes
/// plus occupancy-gap splitting — so a furnished wall doesn't collapse into one
/// giant `unknown_box`.
public struct SurfaceBuilder {

    public enum BuildError: Error, CustomStringConvertible {
        case missingFloorOrWall
        public var description: String {
            "El escaneo necesita al menos piso y pared principal para normalizar la escena."
        }
    }

    public var wallThicknessM: Double
    public var openingParams = OpeningDetector.Params()
    /// The floor's Z=0 anchors to this LOW percentile of the floor corners' heights
    /// (not the mean, not the min). The mean floats above wall bases on uneven
    /// outdoor terrain; the min is hypersensitive to a single phantom triangle below
    /// ground. p5 is within millimeters of the mean on a flat interior floor.
    public var floorAnchorPercentile: Double = 0.05
    /// Surface extents use p0.5/p99.5 of the projected corners instead of min/max, so
    /// a handful of stray LiDAR triangles can't stretch a wall by meters. Deliberately
    /// tighter than p2: on a dense uniform wall each 10cm edge band holds ~2% of the
    /// corners, so p2 would systematically shave real wall — stray triangles are far
    /// rarer than 0.5%. On small clean samples this degrades to exact min/max.
    public var extentPercentile: Double = 0.005
    /// A wall taller than `heightOutlierRatio ×` the walls' dominant (width-weighted
    /// median) top is treated as roof-stretched and clamped down to that eave. 1.4 keeps
    /// normal storey-to-storey variation and small gables, but cuts the 2× fins an
    /// exterior scan produces when the roof merges into a wall's vertical cluster.
    public var heightOutlierRatio: Double = 1.4

    public init(wallThicknessM: Double = 0.10) { self.wallThicknessM = wallThicknessM }

    public func build(from result: PlaneDetector.Result, up: Vector3,
                      scanSource: ScanSource = .measured) throws -> Scene {
        guard let floor = result.floor, let mainWall = result.mainWall else {
            throw BuildError.missingFloorOrWall
        }

        // Target basis: X along the main wall (horizontal), Z up, Y outward.
        let wallHorizontal = up.cross(mainWall.normal)
        let basis = CoordinateNormalizer.makeBasis(
            origin: mainWall.point, wallHorizontal: wallHorizontal, up: up)
        let normalizer = CoordinateNormalizer(basis: basis)

        // Provisional export coords, then shift so the wall starts at X=0 and the
        // floor sits at Z=0. Y is already 0 on the wall plane (basis origin on wall).
        let wallExp = mainWall.corners.map(normalizer.point)
        let floorExp = floor.corners.map(normalizer.point)
        let xWallMin = percentile(wallExp.map(\.x), extentPercentile)
        var zFloor = floorExp.isEmpty ? 0
            : percentile(floorExp.map(\.z), floorAnchorPercentile)
        // Invariant: no wall is born below the floor. On uneven outdoor terrain a
        // wall's base can sit lower than the floor's p5 — anchor to the lowest wall
        // base then (p2 per wall, so a stray triangle can't sink the whole scene).
        let wallBases = result.walls.compactMap { plane -> Double? in
            let zs = plane.corners.map { normalizer.point($0).z }
            return zs.isEmpty ? nil : percentile(zs, extentPercentile)
        }
        if let lowestBase = wallBases.min() { zFloor = min(zFloor, lowestBase) }
        let shift = Vector3(xWallMin, 0, zFloor)

        func toExport(_ world: Vector3) -> Vector3 { normalizer.point(world) - shift }
        func dirExport(_ world: Vector3) -> Vector3 { normalizer.direction(world) }

        var surfaces: [Surface] = []
        surfaces.append(makeFloor(floor, id: "floor", toExport: toExport,
                                  source: scanSource))

        // Every wall, largest first: wall_main, wall_2, wall_3…  (wall_second stays as
        // the id for the first perpendicular wall so older consumers keep working).
        var wallSurfaces: [(surface: Surface, plane: PlaneDetector.DetectedPlane)] = []
        let legacySecond = result.secondWall
        var wallIndex = 1
        for plane in result.walls {
            let id: String
            if plane == mainWall {
                id = "wall_main"
            } else if let second = legacySecond, plane == second {
                id = "wall_second"
            } else {
                wallIndex += 1
                id = "wall_\(wallIndex)"
            }
            let s = makeWall(plane, id: id, toExport: toExport, dirExport: dirExport,
                             source: scanSource)
            wallSurfaces.append((s, plane))
            surfaces.append(s)
        }

        // Drop sparse phantom "fins": a wall whose bounding box is mostly empty AND that
        // is shadowed by a stronger, nearly-parallel wall right next to it is a
        // scatter-ghost of that wall, not real structure — the noise Mateo saw on the
        // exterior patio scan. Needs BOTH conditions, so the dense real walls survive.
        wallSurfaces = suppressGhostWalls(wallSurfaces)
        // Snap grossly over-extended walls down to the building's dominant eave height.
        // On an exterior scan the roof bleeds into a wall's vertical cluster and stretches
        // it to 5m+ while its neighbours sit at ~2.6m; clamp those outliers so the box
        // reads as one storey instead of a few giant fins.
        wallSurfaces = regularizeWallHeights(wallSurfaces)
        // Reconcile the output list: drop suppressed walls, rewrite the height-corrected ones.
        let keptWallIds = Set(wallSurfaces.map { $0.surface.id })
        surfaces.removeAll { $0.type == .wall && !keptWallIds.contains($0.id) }
        for (surface, _) in wallSurfaces {
            if let idx = surfaces.firstIndex(where: { $0.id == surface.id }) {
                surfaces[idx] = surface
            }
        }

        if let ceiling = result.ceiling {
            surfaces.append(makeCeiling(ceiling, id: "ceiling", toExport: toExport,
                                        source: scanSource))
        }

        let openings = detectOpenings(on: wallSurfaces, openingFaces: result.openingFaces,
                                      toExport: toExport, source: scanSource)

        let objects = buildProxies(result.proxyFaces, toExport: toExport, source: scanSource,
                                   mainWallWidth: wallSurfaces.first?.surface.widthM ?? 0,
                                   roomXAxis: wallSurfaces.first?.surface.uAxis ?? .unitX)
        return Scene(originM: .zero, surfaces: surfaces, objects: objects,
                     openings: openings)
    }

    // MARK: - Openings

    private func detectOpenings(
        on walls: [(surface: Surface, plane: PlaneDetector.DetectedPlane)],
        openingFaces: [MeshFace],
        toExport: (Vector3) -> Vector3, source: ScanSource) -> [Opening] {

        guard !walls.isEmpty else { return [] }
        let detector = OpeningDetector(params: openingParams)
        // Opening evidence mapped once into export space.
        let evidence: [MeshFace] = openingFaces.map { f in
            MeshFace(centroid: toExport(f.centroid), normal: f.normal, area: f.area,
                     corners: f.corners.map(toExport), classification: f.classification)
        }

        var out: [Opening] = []
        var counters: [OpeningType: Int] = [:]
        for (surface, plane) in walls {
            // Wall triangles in export space (corners come 3 per face).
            let corners = plane.corners.map(toExport)
            var wallFaces: [MeshFace] = []
            wallFaces.reserveCapacity(corners.count / 3)
            var i = 0
            while i + 2 < corners.count {
                let tri = [corners[i], corners[i + 1], corners[i + 2]]
                wallFaces.append(MeshFace(centroid: (tri[0] + tri[1] + tri[2]) * (1.0 / 3.0),
                                          normal: surface.normal, area: 0, corners: tri))
                i += 3
            }
            let holes = detector.detect(
                wallFaces: wallFaces, openingFaces: evidence,
                origin: surface.originM, uAxis: surface.uAxis, vAxis: surface.vAxis,
                normal: surface.normal, widthM: surface.widthM, heightM: surface.heightM)

            for hole in holes {
                let n = counters[hole.type, default: 0] + 1
                counters[hole.type] = n
                let origin = surface.originM
                    + surface.uAxis * hole.uM + surface.vAxis * hole.vM
                out.append(Opening(
                    id: String(format: "\(hole.type.rawValue)_%03d", n),
                    type: hole.type, hostSurfaceId: surface.id, originM: origin,
                    normal: surface.normal, uAxis: surface.uAxis, vAxis: surface.vAxis,
                    widthM: hole.widthM, heightM: hole.heightM,
                    source: source, confidence: hole.confidence))
            }
        }
        return out
    }

    // MARK: - Ghost-wall suppression

    /// Suppresses phantom "fins" — the scatter-ghosts an exterior/orbit scan sprays around
    /// the real walls. A DENSE wall (scanned area ≥ `ghostFillRatio` of its bounding box)
    /// is always kept. A SPARSE wall (huge box over almost no points) is kept only if it is
    /// corroborated BOTH ways: it forms a corner with a dense wall (real walls connect;
    /// floating fins don't), AND it is not merely a shadow of a stronger nearly-parallel
    /// wall beside it. Failing either → it's noise. Needing density-or-both-votes keeps
    /// every genuine wall (validated on the real patio scan: 10→5 walls, box + laundry).
    public var ghostFillRatio: Double = 0.16
    public var ghostMaxOffsetM: Double = 1.5
    public var ghostParallelDeg: Double = 20
    /// Two walls form a corner when their normals are within this of perpendicular…
    public var cornerPerpDeg: Double = 25
    /// …and their horizontal footprints pass within this distance (m) of each other.
    public var cornerGapM: Double = 0.6

    private func suppressGhostWalls(
        _ walls: [(surface: Surface, plane: PlaneDetector.DetectedPlane)])
        -> [(surface: Surface, plane: PlaneDetector.DetectedPlane)] {
        guard walls.count > 1 else { return walls }
        let cosPar = cos(ghostParallelDeg * .pi / 180)
        let sinPerp = sin(cornerPerpDeg * .pi / 180)

        func fill(_ w: Surface, _ p: PlaneDetector.DetectedPlane) -> Double {
            let bbox = w.widthM * w.heightM
            return bbox > 0 ? p.area / bbox : 1
        }
        // Footprint overlap fraction of `w` covered by `a`, along a's in-plane axis.
        func overlapFraction(_ w: Surface, _ a: Surface) -> Double {
            let wLo = w.originM.dot(a.uAxis), wHi = wLo + w.widthM
            let aLo = a.originM.dot(a.uAxis), aHi = aLo + a.widthM
            let ov = min(wHi, aHi) - max(wLo, aLo)
            return w.widthM > 0 ? max(0, ov) / w.widthM : 0
        }
        // Horizontal (XY) footprint segment of a wall: originM → originM + width·uAxis.
        func segmentXY(_ s: Surface) -> (Vector3, Vector3) {
            let a = Vector3(s.originM.x, s.originM.y, 0)
            let b = a + Vector3(s.uAxis.x, s.uAxis.y, 0) * s.widthM
            return (a, b)
        }
        func segmentDistanceXY(_ w: Surface, _ a: Surface) -> Double {
            let (p1, p2) = segmentXY(w), (q1, q2) = segmentXY(a)
            func pointSeg(_ p: Vector3, _ s: Vector3, _ e: Vector3) -> Double {
                let d = e - s
                let l2 = d.dot(d)
                let t = l2 <= 1e-9 ? 0 : max(0, min(1, (p - s).dot(d) / l2))
                return (p - (s + d * t)).length
            }
            return min(pointSeg(p1, q1, q2), pointSeg(p2, q1, q2),
                       pointSeg(q1, p1, p2), pointSeg(q2, p1, p2))
        }

        let dense = walls.filter { fill($0.surface, $0.plane) >= ghostFillRatio }
        return walls.filter { w in
            guard fill(w.surface, w.plane) < ghostFillRatio else { return true } // dense → keep
            // Vote 1: must corner with a dense wall (else it's a floating fin).
            let hasCorner = dense.contains { d in
                d.surface.id != w.surface.id
                    && abs(d.surface.normal.dot(w.surface.normal)) <= sinPerp     // perpendicular
                    && segmentDistanceXY(w.surface, d.surface) <= cornerGapM
            }
            guard hasCorner else { return false }
            // Vote 2: must not be a shadow of a stronger nearly-parallel wall beside it.
            let shadowed = walls.contains { a in
                a.surface.id != w.surface.id
                    && a.plane.area > w.plane.area * 1.5                     // clearly stronger
                    && abs(a.surface.normal.dot(w.surface.normal)) >= cosPar  // (anti)parallel
                    && abs((w.surface.originM - a.surface.originM).dot(a.surface.normal)) <= ghostMaxOffsetM
                    && overlapFraction(w.surface, a.surface) >= 0.5
            }
            return !shadowed
        }
    }

    // MARK: - Wall height regularization

    /// Clamps roof-stretched walls to the building's dominant eave. Walls share the
    /// floor as their base (Z=0 after the scene shift, vAxis = +Z), so a wall's top is
    /// `originM.z + heightM`. The dominant eave is the width-weighted median of those
    /// tops — the widest walls (the real façades) carry the vote, a thin phantom fin
    /// can't move it. Any wall whose top exceeds `heightOutlierRatio ×` the eave is
    /// clamped down to it; the rest are untouched.
    private func regularizeWallHeights(
        _ walls: [(surface: Surface, plane: PlaneDetector.DetectedPlane)])
        -> [(surface: Surface, plane: PlaneDetector.DetectedPlane)] {
        guard walls.count >= 2 else { return walls }
        let tops = walls.map { $0.surface.originM.z + $0.surface.heightM }
        let weights = walls.map { max($0.surface.widthM, 1e-3) }
        let eave = weightedMedian(values: tops, weights: weights)
        guard eave > 0 else { return walls }
        return walls.map { item in
            let base = item.surface.originM.z
            let top = base + item.surface.heightM
            guard top > eave * heightOutlierRatio else { return item }
            var s = item.surface
            s.heightM = max(eave - base, 1e-3)
            return (s, item.plane)
        }
    }

    private func weightedMedian(values: [Double], weights: [Double]) -> Double {
        let pairs = zip(values, weights).sorted { $0.0 < $1.0 }
        let total = weights.reduce(0, +)
        guard total > 0 else { return values.sorted(by: <)[values.count / 2] }
        var acc = 0.0
        for (v, w) in pairs {
            acc += w
            if acc >= total / 2 { return v }
        }
        return pairs.last?.0 ?? 0
    }

    // MARK: - Surfaces

    private func extents(_ corners: [Vector3], u: Vector3, v: Vector3, n: Vector3)
        -> (originM: Vector3, width: Double, height: Double) {
        let us = corners.map { $0.dot(u) }
        let vs = corners.map { $0.dot(v) }
        let ws = corners.map { $0.dot(n) }
        // Percentile extents (p2/p98 by default): robust to the stray triangles a
        // real capture always contains; exact min/max on small clean samples.
        let uMin = percentile(us, extentPercentile)
        let uMax = percentile(us, 1 - extentPercentile)
        let vMin = percentile(vs, extentPercentile)
        let vMax = percentile(vs, 1 - extentPercentile)
        let w = ws.isEmpty ? 0 : ws.reduce(0, +) / Double(ws.count)
        let origin = u * uMin + v * vMin + n * w
        return (origin, uMax - uMin, vMax - vMin)
    }

    private func makeWall(_ plane: PlaneDetector.DetectedPlane, id: String,
                          toExport: (Vector3) -> Vector3, dirExport: (Vector3) -> Vector3,
                          source: ScanSource) -> Surface {
        let rawNormal = dirExport(plane.normal).normalized()
        let vAxis = Vector3.unitZ                          // vertical (walls are upright)
        let uAxis = vAxis.cross(rawNormal).normalized()    // horizontal in-plane axis
        // Recompute the stored normal from the axes so cross(uAxis,vAxis)==normal EXACTLY
        // (real captures give a slightly tilted rawNormal; this projects it horizontal).
        let normalExp = uAxis.cross(vAxis).normalized()
        let corners = plane.corners.map(toExport)
        let (origin, width, height) = extents(corners, u: uAxis, v: vAxis, n: normalExp)
        // Prefer the thickness measured from the wall's two scanned faces (exterior/orbit
        // capture); fall back to the default when only one face was seen.
        return Surface(id: id, type: .wall, originM: origin, normal: normalExp,
                       uAxis: uAxis, vAxis: vAxis,
                       widthM: max(width, 1e-3), heightM: max(height, 1e-3),
                       thicknessM: plane.thicknessM ?? wallThicknessM, source: source,
                       confidence: confidence(for: plane))
    }

    private func makeFloor(_ plane: PlaneDetector.DetectedPlane, id: String,
                           toExport: (Vector3) -> Vector3, source: ScanSource) -> Surface {
        let corners = plane.corners.map(toExport)
        let (origin, width, height) = extents(corners, u: .unitX, v: .unitY, n: .unitZ)
        return Surface(id: id, type: .floor, originM: origin, normal: .unitZ,
                       uAxis: .unitX, vAxis: .unitY,
                       widthM: max(width, 1e-3), heightM: max(height, 1e-3),
                       thicknessM: 0, source: source, confidence: confidence(for: plane))
    }

    private func makeCeiling(_ plane: PlaneDetector.DetectedPlane, id: String,
                             toExport: (Vector3) -> Vector3, source: ScanSource) -> Surface {
        // vAxis = -Y so that cross(uAxis,vAxis) == normal (0,0,-1) exactly (ceiling faces down).
        let uAxis = Vector3.unitX
        let vAxis = Vector3(0, -1, 0)
        let normal = uAxis.cross(vAxis).normalized()   // == (0,0,-1)
        let corners = plane.corners.map(toExport)
        let (origin, width, height) = extents(corners, u: uAxis, v: vAxis, n: normal)
        return Surface(id: id, type: .ceiling, originM: origin, normal: normal,
                       uAxis: uAxis, vAxis: vAxis,
                       widthM: max(width, 1e-3), heightM: max(height, 1e-3),
                       thicknessM: 0, source: source, confidence: confidence(for: plane))
    }

    private func confidence(for plane: PlaneDetector.DetectedPlane) -> Double {
        min(1.0, 0.6 + plane.area * 0.05)
    }

    // MARK: - Proxy objects

    /// Voxel size (m) for connected-components clustering of proxy faces. 12cm keeps
    /// distinct furniture apart (the old 20cm bridged every touching object).
    public var proxyVoxel = 0.12
    /// Min ratio of face area to bounding-box surface area. A real object's scanned
    /// faces fill its box; scattered noise has tiny area in a huge box → rejected.
    public var minProxyDensity = 0.15
    /// 1-D occupancy gap (m) along a cluster's longest horizontal axis that splits it
    /// into separate objects.
    public var proxySplitGapM = 0.25
    /// A cluster spanning more than this fraction of the main wall's width gets the
    /// aggressive split treatment (it is almost certainly several objects in a row).
    public var megaBlobSpanFraction = 0.6

    private func buildProxies(_ faces: [MeshFace], toExport: (Vector3) -> Vector3,
                              source: ScanSource, mainWallWidth: Double,
                              roomXAxis: Vector3) -> [ProxyObject] {
        guard !faces.isEmpty else { return [] }

        // Classification first: table/seat faces cluster separately from unclassified
        // ones, so a desk touching a bed still comes out as two objects.
        var byClass: [UInt8: [MeshFace]] = [:]
        for f in faces {
            let k = f.classification.flatMap(FaceClass.init(rawValue:))
            byClass[(k?.isFurniture ?? false) ? f.classification! : 0, default: []].append(f)
        }

        var clusters: [(faces: [MeshFace], klass: FaceClass?)] = []
        for (raw, group) in byClass {
            let klass = FaceClass(rawValue: raw).flatMap { $0 == .none ? nil : $0 }
            for c in clusterFaces(group, cell: proxyVoxel) {
                clusters.append((c, klass))
            }
        }

        var objects: [ProxyObject] = []
        var index = 1
        for cluster in clusters.sorted(by: { $0.faces.count > $1.faces.count }) {
            // Mega-blobs spanning most of the wall are split at occupancy gaps before
            // any acceptance check.
            let pieces = splitAtGaps(cluster.faces, toExport: toExport,
                                     wallWidth: mainWallWidth)
            for piece in pieces {
                guard let proxy = makeProxy(piece, klass: cluster.klass,
                                            toExport: toExport, source: source,
                                            index: index, roomXAxis: roomXAxis)
                else { continue }
                objects.append(proxy)
                index += 1
            }
        }
        return objects
    }

    private func makeProxy(_ cluster: [MeshFace], klass: FaceClass?,
                           toExport: (Vector3) -> Vector3, source: ScanSource,
                           index: Int, roomXAxis: Vector3) -> ProxyObject? {
        guard cluster.count >= 8 else { return nil }
        let area = cluster.reduce(0) { $0 + $1.area }
        guard area >= 0.08 else { return nil }
        // Oriented box by PCA of the horizontal footprint (a desk against an angled
        // wall keeps its real yaw). Square-ish footprints fall back to room-aligned.
        let exportFaces = cluster.map { f in
            MeshFace(centroid: toExport(f.centroid), normal: f.normal, area: f.area,
                     corners: f.corners.map(toExport), classification: f.classification)
        }
        var fitter = OrientedBoxFitter()
        fitter.extentPercentile = extentPercentile
        guard let box = fitter.fit(exportFaces, fallbackXAxis: roomXAxis) else { return nil }
        let dims = box.dimensionsM
        guard dims.x > 0.05, dims.y > 0.05, dims.z > 0.05 else { return nil }
        // Density gate: reject sparse clusters that merely span a large volume
        // (the classic "room-sized box from scattered noise" artifact). The oriented
        // box hugs the object tighter than the old AABB, so this only gets stricter.
        let bboxSurface = 2 * (dims.x * dims.y + dims.y * dims.z + dims.x * dims.z)
        let density = bboxSurface > 0 ? area / bboxSurface : 0
        guard density >= minProxyDensity else { return nil }
        let type: String
        switch klass {
        case .table: type = "table"
        case .seat: type = "chair"
        default: type = "unknown_box"
        }
        return ProxyObject(
            id: String(format: "proxy_%03d", index), type: type,
            centerM: box.centerM, xAxis: box.xAxis, yAxis: box.yAxis, zAxis: box.zAxis,
            dimensionsM: dims, source: source,
            confidence: klass != nil ? 0.7 : 0.5)
    }

    /// Split a cluster along its longest horizontal axis wherever the 1-D occupancy
    /// histogram has a gap ≥ `proxySplitGapM`. Furniture standing in a row against a
    /// wall merges through the wall's noise band; real objects still leave air gaps.
    private func splitAtGaps(_ cluster: [MeshFace], toExport: (Vector3) -> Vector3,
                             wallWidth: Double) -> [[MeshFace]] {
        guard cluster.count >= 16 else { return [cluster] }
        let centroids = cluster.map { toExport($0.centroid) }
        let xs = centroids.map(\.x), ys = centroids.map(\.y)
        let spanX = (xs.max() ?? 0) - (xs.min() ?? 0)
        let spanY = (ys.max() ?? 0) - (ys.min() ?? 0)
        // Only bother when the cluster is suspiciously wide.
        let span = max(spanX, spanY)
        guard wallWidth > 0, span >= wallWidth * megaBlobSpanFraction else { return [cluster] }

        let alongX = spanX >= spanY
        let coord: (Int) -> Double = { alongX ? xs[$0] : ys[$0] }
        let lo = (alongX ? xs.min() : ys.min()) ?? 0

        let bin = 0.10
        let n = Int((span / bin).rounded(.up)) + 1
        var hist = [Int](repeating: 0, count: n)
        for i in cluster.indices { hist[Int((coord(i) - lo) / bin)] += 1 }

        // Cut points: runs of ≥ gap/bin empty bins.
        let gapBins = max(1, Int((proxySplitGapM / bin).rounded()))
        var cuts: [Double] = []
        var runStart: Int? = nil
        for (b, count) in hist.enumerated() {
            if count == 0 {
                if runStart == nil { runStart = b }
            } else if let start = runStart {
                if b - start >= gapBins {
                    cuts.append(lo + (Double(start + b) / 2) * bin)
                }
                runStart = nil
            }
        }
        guard !cuts.isEmpty else { return [cluster] }

        var buckets: [[MeshFace]] = Array(repeating: [], count: cuts.count + 1)
        for i in cluster.indices {
            let c = coord(i)
            let slot = cuts.firstIndex(where: { c < $0 }) ?? cuts.count
            buckets[slot].append(cluster[i])
        }
        return buckets.filter { !$0.isEmpty }
    }

    /// Connected-components clustering over a voxel grid (O(n)). Faces whose centroids
    /// fall in the same or adjacent voxels (26-neighborhood) are grouped.
    private func clusterFaces(_ faces: [MeshFace], cell: Double) -> [[MeshFace]] {
        VoxelClustering.components(faces, position: { $0.centroid }, cell: cell)
    }
}

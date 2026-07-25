import Foundation

/// ARKit per-face mesh classification, mirrored framework-free so the detector can
/// consume it off-device in tests. Raw values match `ARMeshClassification`.
public enum FaceClass: UInt8 {
    case none = 0
    case wall = 1
    case floor = 2
    case ceiling = 3
    case table = 4
    case seat = 5
    case window = 6
    case door = 7

    /// Structural surfaces (candidates for planes).
    var isStructure: Bool { self == .wall || self == .floor || self == .ceiling }
    /// Furniture classes (never part of a wall/floor plane).
    var isFurniture: Bool { self == .table || self == .seat }
    /// Opening classes (glass/door leafs — evidence for `openings[]`).
    var isOpening: Bool { self == .window || self == .door }
}

/// Deterministic plane detection over a reconstructed mesh sample. No ARKit, no
/// LLM — pure geometry (normals vs gravity + area-weighted clustering), optionally
/// sharpened by ARKit's per-face classification when the capture provides it.
/// Recognizes the floor, an optional ceiling and **every** wall above the minimum
/// area (not just two), and splits the remaining faces into furniture candidates
/// (`proxyFaces`) and window/door evidence (`openingFaces`).
public struct PlaneDetector {

    public struct Tolerances {
        /// Max angle (deg) from up for a face to count as horizontal.
        public var horizontalAngleDeg: Double = 25
        /// Max angle (deg) from the horizontal plane for a face to count as vertical.
        public var verticalAngleDeg: Double = 25
        /// Angular bucket (deg) for grouping wall directions.
        public var wallDirectionBucketDeg: Double = 20
        /// Max distance (m) between parallel planes to be the same surface.
        public var planeOffsetTolerance: Double = 0.15
        /// Min total area (m^2) for a cluster to be a surface.
        public var minSurfaceArea: Double = 0.2
        /// Two walls count as a corner when their normals are within this angle of 90°.
        public var perpendicularToleranceDeg: Double = 25
        /// A face within this distance of a detected plane (and roughly parallel to it)
        /// is considered part of that surface, not a protruding object.
        public var proxyPlaneDistance: Double = 0.15
        /// Max angle (deg) between a face and a plane normal to count as "on" that plane.
        public var proxyAlignmentDeg: Double = 30
        /// Faces farther than this (m) behind a wall (exterior side) are discarded as
        /// mirror/glass reflections.
        public var wallClipMargin: Double = 0.05
        /// When ≥ this fraction of a vertical cluster's area is classified as
        /// furniture, the whole cluster is furniture (a wardrobe front, not a wall).
        public var furnitureVoteFraction: Double = 0.5
        /// Real walls need this much area (m²)… a box side (0.4 m²) must not count.
        public var minWallArea: Double = 1.0
        /// …and this much vertical extent (m). Furniture is wide but short.
        public var minWallHeightM: Double = 1.0
        /// Voxel cell (m) for the connectivity check that splits a WALL cluster into
        /// spatially separate pieces. There's no material at all inside a window/door
        /// gap, so "bridging" it is really "did the two occupied sides land in
        /// adjacent voxel bins" — with a 1-ring neighborhood that reliably bridges any
        /// real gap smaller than this cell (phase-independent) and reliably SPLITS any
        /// real gap of 2× this cell or more. Sized above the widest expected window/
        /// door (~1.2–1.5m) so openings never fracture one physical wall, while an
        /// inter-room jump (several meters, no material at all in between) still splits.
        public var wallConnectivityGapM: Double = 1.5
        /// Same idea for floor/ceiling: furniture shadows create small real gaps, but
        /// a scan that wandered into a second room must not fuse into one giant slab.
        public var horizontalConnectivityGapM: Double = 1.5
        /// Post-clustering repair: two wall clusters whose normals are within this
        /// angle (deg)… (the greedy direction bucketing seeds clusters off their first
        /// face, so one bowed physical wall can land in two buckets 15° apart).
        public var wallMergeAngleDeg: Double = 10
        /// …whose planes are within this offset (m) of each other…
        public var wallMergeOffsetM: Double = 0.2
        /// …and whose horizontal extents overlap or gap by less than this (m), are the
        /// SAME physical wall and get merged. Small enough not to re-join what the
        /// connectivity split deliberately separated (≥ wallConnectivityGapM apart).
        public var wallMergeUGapM: Double = 0.5
        /// Exterior/orbit scans capture BOTH faces of a wall (you walk around it), so a
        /// single physical wall shows up as two clusters with near-opposite normals,
        /// separated by the wall thickness. Two such clusters whose plane offset is in
        /// `[doubleFaceMinOffsetM, doubleFaceMaxOffsetM]` (a few cm to ~a foot: real wall
        /// thicknesses) and whose footprints overlap are paired into ONE wall carrying
        /// that measured thickness — instead of the two paper-thin duplicate walls that
        /// made exterior scans unusable. Below the min = coincident duplicate (handled by
        /// the coplanar merge); above the max = two genuinely separate parallel walls.
        public var doubleFaceMinOffsetM: Double = 0.02
        public var doubleFaceMaxOffsetM: Double = 0.35
        /// A real interior ceiling spans roughly the floor's footprint. On an open/
        /// exterior scan there is no ceiling — the "highest horizontal-down cluster" is
        /// just the roof edge seen from outside, a thin strip. Emit the ceiling only when
        /// its scanned area is at least this fraction of the floor's, so a roof sliver
        /// isn't fabricated into a floating cieloraso.
        public var ceilingMinFloorAreaFraction: Double = 0.35
        public init() {}
    }

    public struct DetectedPlane: Equatable {
        public enum Kind: String { case floor, ceiling, wall }
        public var kind: Kind
        public var point: Vector3         // area-weighted centroid (world)
        public var normal: Vector3        // area-weighted unit normal (world)
        public var area: Double
        public var corners: [Vector3]     // member triangle corners (world), 3 per face
        /// Measured wall thickness (m) when this wall was paired from its two scanned
        /// faces (exterior/orbit capture); nil when only one face was seen, in which
        /// case `SurfaceBuilder` falls back to its default `wallThicknessM`.
        public var thicknessM: Double? = nil

        public init(kind: Kind, point: Vector3, normal: Vector3, area: Double,
                    corners: [Vector3], thicknessM: Double? = nil) {
            self.kind = kind; self.point = point; self.normal = normal
            self.area = area; self.corners = corners; self.thicknessM = thicknessM
        }
    }

    public struct Result {
        public var floor: DetectedPlane?
        /// Every wall above the minimum area, largest first. `walls[0]` is the main wall.
        public var walls: [DetectedPlane]
        public var ceiling: DetectedPlane?
        /// Faces that belong to no detected plane — furniture/object candidates.
        public var proxyFaces: [MeshFace]
        /// Faces ARKit classified as window/door — evidence for opening detection.
        public var openingFaces: [MeshFace]

        public var mainWall: DetectedPlane? { walls.first }

        /// First wall roughly perpendicular to the main wall (legacy accessor).
        public var secondWall: DetectedPlane? {
            guard let main = walls.first else { return nil }
            return walls.dropFirst().first { abs($0.normal.dot(main.normal)) < 0.5 }
        }

        public init(floor: DetectedPlane?, walls: [DetectedPlane],
                    ceiling: DetectedPlane?, proxyFaces: [MeshFace],
                    openingFaces: [MeshFace] = []) {
            self.floor = floor; self.walls = walls; self.ceiling = ceiling
            self.proxyFaces = proxyFaces; self.openingFaces = openingFaces
        }

        /// Legacy shape used by older call sites/tests: explicit main + second wall.
        public init(floor: DetectedPlane?, mainWall: DetectedPlane?,
                    secondWall: DetectedPlane?, ceiling: DetectedPlane?,
                    proxyFaces: [MeshFace], openingFaces: [MeshFace] = []) {
            self.init(floor: floor, walls: [mainWall, secondWall].compactMap { $0 },
                      ceiling: ceiling, proxyFaces: proxyFaces, openingFaces: openingFaces)
        }
    }

    public var tol: Tolerances
    public init(tolerances: Tolerances = Tolerances()) { self.tol = tolerances }

    public func detect(_ sample: MeshSample) -> Result {
        let up = sample.up.normalized()
        let cosHoriz = cos(tol.horizontalAngleDeg * .pi / 180)
        let sinVert = sin(tol.verticalAngleDeg * .pi / 180)

        var horizontalUp: [MeshFace] = []
        var horizontalDown: [MeshFace] = []
        var vertical: [MeshFace] = []
        var openingFaces: [MeshFace] = []
        var forcedFurniture: [MeshFace] = []

        for f in sample.faces {
            let klass = f.classification.flatMap(FaceClass.init(rawValue:))
            // Window/door faces are pulled out FIRST: glass returns sit exactly on the
            // wall plane and would otherwise fill the hole the opening detector needs.
            if let klass, klass.isOpening {
                openingFaces.append(f)
                continue
            }
            // Furniture-classified faces never join structural planes, no matter how
            // flat and vertical a wardrobe front is.
            if let klass, klass.isFurniture {
                forcedFurniture.append(f)
                continue
            }
            let d = f.normal.dot(up)
            if d >= cosHoriz {
                horizontalUp.append(f)
            } else if d <= -cosHoriz {
                horizontalDown.append(f)
            } else if abs(d) <= sinVert {
                vertical.append(f)
            }
            // Oblique unclassified faces fall through: they are re-evaluated in the
            // proxy pass below against the detected planes.
        }

        // Floor/ceiling: bucket by height, THEN split each bucket into spatially
        // connected components — a scan that wandered into a second room at the same
        // floor height must not fuse into one giant slab spanning both.
        let horizAxes = VoxelClustering.perpendicularAxes(to: up)
        func splitConnected(_ faces: [MeshFace], normal: Vector3, gap: Double) -> [[MeshFace]] {
            guard faces.count > 1 else { return faces.isEmpty ? [] : [faces] }
            let (a, b) = normal.distance(to: up) < 1e-6 || normal.distance(to: up * -1) < 1e-6
                ? horizAxes : VoxelClustering.perpendicularAxes(to: normal)
            return VoxelClustering.components(faces, position: { f in
                Vector3(f.centroid.dot(a), f.centroid.dot(b), 0)
            }, cell: gap)
        }

        let floorClusters = clusterByHeight(horizontalUp, up: up)
            .flatMap { splitConnected($0, normal: up, gap: tol.horizontalConnectivityGapM) }
        let floor = floorClusters
            .filter { totalArea($0) >= tol.minSurfaceArea }
            .min { meanHeight($0, up) < meanHeight($1, up) ? true : false }
            .map { makePlane($0, kind: .floor) }

        // Ceiling (optional): highest horizontal-down cluster — but only when it covers
        // a real fraction of the floor. On an open/exterior scan the top strip is just
        // the roof edge seen from outside, not a cieloraso, and must not be fabricated.
        let ceilingClusters = clusterByHeight(horizontalDown, up: up)
            .flatMap { splitConnected($0, normal: up, gap: tol.horizontalConnectivityGapM) }
        let ceiling = ceilingClusters
            .filter { totalArea($0) >= tol.minSurfaceArea }
            .max { meanHeight($0, up) < meanHeight($1, up) }
            .flatMap { cluster -> DetectedPlane? in
                if let floorArea = floor?.area, floorArea > 0,
                   totalArea(cluster) < floorArea * tol.ceilingMinFloorAreaFraction {
                    return nil   // roof sliver on an open scan — not a ceiling
                }
                return makePlane(cluster, kind: .ceiling)
            }

        // Walls: cluster vertical faces by direction+offset, THEN split each bucket
        // into spatially connected components (two unrelated walls can share a
        // direction+offset bucket by coincidence — e.g. parallel exterior walls of
        // different rooms reached mid-scan — and must not become one fake wall
        // stretched between them).
        var wallCandidates: [[MeshFace]] = []
        for rawCluster in clusterByDirection(vertical, up: up) {
            let normal = horizontalNormal(makePlane(rawCluster, kind: .wall).normal, up: up)
            wallCandidates.append(contentsOf:
                splitConnected(rawCluster, normal: normal, gap: tol.wallConnectivityGapM))
        }

        // Repair the greedy bucketing: fragments of the SAME physical wall that landed
        // in different direction buckets get merged back — BEFORE the size filters, so
        // two small fragments that together clear minWallArea survive.
        wallCandidates = mergeCoplanarWalls(wallCandidates, up: up)

        // Pair the two faces of a wall seen from both sides (exterior/orbit capture)
        // into one cluster with a measured thickness, so an exterior wall stops coming
        // out as two overlapping paper-thin duplicates.
        let paired = pairDoubleFacedWalls(wallCandidates, up: up)

        // Accept every candidate that looks like an actual wall (largest first):
        // enough area AND enough vertical extent — a box/bed side is wide but short,
        // and must stay a furniture candidate. Classification votes demote wardrobe
        // fronts too.
        var wallFaceClusters: [(faces: [MeshFace], thickness: Double?)] = []
        for item in paired {
            let cluster = item.faces
            guard totalArea(cluster) >= tol.minWallArea else { continue }
            let heights = cluster.map { $0.centroid.dot(up) }
            let extent = (heights.max() ?? 0) - (heights.min() ?? 0)
            guard extent >= tol.minWallHeightM else { continue }
            let furnArea = cluster.reduce(0.0) {
                let k = $1.classification.flatMap(FaceClass.init(rawValue:))
                return $0 + ((k?.isFurniture ?? false) ? $1.area : 0)
            }
            if furnArea / totalArea(cluster) >= tol.furnitureVoteFraction {
                forcedFurniture.append(contentsOf: cluster)
            } else {
                wallFaceClusters.append(item)
            }
        }
        wallFaceClusters.sort { totalArea($0.faces) > totalArea($1.faces) }
        let walls = wallFaceClusters.map { item -> DetectedPlane in
            var plane = makePlane(item.faces, kind: .wall)
            plane.thicknessM = item.thickness
            return plane
        }

        // Proxy candidates = faces on no detected surface AND not behind a wall
        // (mirror/glass reflections read as a phantom room behind the plane).
        let planes = [floor, ceiling].compactMap { $0 } + walls
        let alignCos = cos(tol.proxyAlignmentDeg * .pi / 180)
        let roomRef = floor?.point   // interior reference

        func behindAnyWall(_ f: MeshFace) -> Bool {
            guard let roomRef else { return false }
            for w in walls {
                let roomSign: Double = (roomRef - w.point).dot(w.normal) >= 0 ? 1 : -1
                let faceSide = (f.centroid - w.point).dot(w.normal)
                if faceSide * roomSign < -tol.wallClipMargin { return true }
            }
            return false
        }

        func onAnyPlane(_ f: MeshFace) -> Bool {
            planes.contains { p in
                abs((f.centroid - p.point).dot(p.normal)) <= tol.proxyPlaneDistance
                    && abs(f.normal.dot(p.normal)) >= alignCos
            }
        }

        var proxyFaces: [MeshFace] = []
        for f in sample.faces {
            let klass = f.classification.flatMap(FaceClass.init(rawValue:))
            if let klass, klass.isOpening { continue }        // already in openingFaces
            let forced = (klass?.isFurniture ?? false)
            if (forced || !onAnyPlane(f)) && !behindAnyWall(f) {
                proxyFaces.append(f)
            }
        }
        _ = forcedFurniture // membership handled by the classification checks above

        return Result(floor: floor, walls: walls, ceiling: ceiling,
                      proxyFaces: proxyFaces, openingFaces: openingFaces)
    }

    // MARK: - Coplanar wall repair

    /// Merges wall face-clusters that are really fragments of one physical wall:
    /// same-facing normals within `wallMergeAngleDeg`, plane offset within
    /// `wallMergeOffsetM`, and horizontal extents overlapping or within
    /// `wallMergeUGapM`. Runs to a fixed point so chains (A–B–C) collapse fully.
    ///
    /// Normals are compared SIGNED (no abs): the two faces of a thin partition wall
    /// scanned from both rooms have opposite normals at almost the same offset, and
    /// merging them would cancel the area-weighted normal into garbage — they stay
    /// two walls, which is the pre-existing behavior.
    private func mergeCoplanarWalls(_ clusters: [[MeshFace]], up: Vector3) -> [[MeshFace]] {
        guard clusters.count > 1 else { return clusters }
        let cosMerge = cos(tol.wallMergeAngleDeg * .pi / 180)

        struct Fragment {
            var faces: [MeshFace]
            var normal: Vector3      // area-weighted horizontal normal
            var centroid: Vector3    // area-weighted centroid
        }

        func stats(_ faces: [MeshFace]) -> Fragment {
            var area = 0.0
            var centroid = Vector3.zero
            var normal = Vector3.zero
            for f in faces {
                area += f.area
                centroid = centroid + f.centroid * f.area
                normal = normal + f.normal * f.area
            }
            if area > 0 { centroid = centroid * (1.0 / area) }
            return Fragment(faces: faces,
                            normal: horizontalNormal(normal.normalized(), up: up),
                            centroid: centroid)
        }

        // Extent of a fragment along an arbitrary in-plane axis — always evaluated on
        // the SAME axis for both fragments of a pair, so slightly divergent normals
        // (≤ wallMergeAngleDeg) can't shift the intervals against each other.
        func extent(_ f: Fragment, along uAxis: Vector3) -> (min: Double, max: Double) {
            var lo = Double.infinity, hi = -Double.infinity
            for face in f.faces {
                for c in face.corners {
                    let u = c.dot(uAxis)
                    lo = min(lo, u); hi = max(hi, u)
                }
            }
            return (lo, hi)
        }

        var fragments = clusters.map(stats)

        var merged = true
        while merged {
            merged = false
            outer: for i in 0..<fragments.count {
                for j in (i + 1)..<fragments.count {
                    let a = fragments[i], b = fragments[j]
                    // Same-facing normals (signed).
                    guard a.normal.dot(b.normal) >= cosMerge else { continue }
                    // Same plane (offset along a's normal).
                    let offset = abs((b.centroid - a.centroid).dot(a.normal))
                    guard offset <= tol.wallMergeOffsetM else { continue }
                    // Adjacent or overlapping horizontal extents, on a common axis.
                    let uAxis = up.cross(a.normal).normalized()
                    let ea = extent(a, along: uAxis), eb = extent(b, along: uAxis)
                    let gap = max(ea.min, eb.min) > min(ea.max, eb.max)
                        ? max(ea.min, eb.min) - min(ea.max, eb.max) : 0
                    guard gap <= tol.wallMergeUGapM else { continue }

                    fragments[i] = stats(a.faces + b.faces)
                    fragments.remove(at: j)
                    merged = true
                    break outer
                }
            }
        }
        return fragments.map(\.faces)
    }

    // MARK: - Double-faced wall pairing

    /// Pairs the two scanned faces of ONE physical wall into a single cluster with a
    /// measured thickness. On an exterior/orbit scan you walk around the wall and the
    /// LiDAR captures both sides, so the wall arrives as two clusters with near-opposite
    /// normals, offset by the wall thickness, footprints overlapping. Left alone they
    /// become two paper-thin duplicate walls (the "paredes duplicadas" of the exterior
    /// scan). Here they collapse to one wall whose `thickness` is the plane offset.
    ///
    /// The merged cluster keeps the LARGER side's facing; the minority side's face
    /// normals are flipped first so the area-weighted normal reinforces instead of
    /// cancelling (the cancellation is exactly why the same-facing coplanar merge
    /// refuses opposite normals). Same-facing fragments are already handled upstream by
    /// `mergeCoplanarWalls`; genuinely separate parallel walls sit farther apart than
    /// `doubleFaceMaxOffsetM` and are left untouched.
    private func pairDoubleFacedWalls(_ clusters: [[MeshFace]], up: Vector3)
        -> [(faces: [MeshFace], thickness: Double?)] {
        guard clusters.count > 1 else { return clusters.map { ($0, nil) } }
        let cosOpp = cos(tol.wallMergeAngleDeg * .pi / 180)

        struct Frag { var faces: [MeshFace]; var normal: Vector3; var centroid: Vector3; var area: Double }
        func stats(_ faces: [MeshFace]) -> Frag {
            var area = 0.0, centroid = Vector3.zero, normal = Vector3.zero
            for f in faces {
                area += f.area
                centroid = centroid + f.centroid * f.area
                normal = normal + f.normal * f.area
            }
            if area > 0 { centroid = centroid * (1.0 / area) }
            return Frag(faces: faces,
                        normal: horizontalNormal(normal.normalized(), up: up),
                        centroid: centroid, area: area)
        }
        func extent(_ f: Frag, along axis: Vector3) -> (min: Double, max: Double) {
            var lo = Double.infinity, hi = -Double.infinity
            for face in f.faces {
                for c in face.corners { let u = c.dot(axis); lo = min(lo, u); hi = max(hi, u) }
            }
            return (lo, hi)
        }

        var frags = clusters.map(stats)
        var thickness = [Double?](repeating: nil, count: frags.count)
        var alive = [Bool](repeating: true, count: frags.count)

        var changed = true
        while changed {
            changed = false
            outer: for i in 0..<frags.count where alive[i] {
                for j in (i + 1)..<frags.count where alive[j] {
                    let a = frags[i], b = frags[j]
                    // Near-opposite facings (the two sides of one wall).
                    guard a.normal.dot(b.normal) <= -cosOpp else { continue }
                    // Plane offset along a's normal within a plausible wall thickness.
                    let offset = abs((b.centroid - a.centroid).dot(a.normal))
                    guard offset >= tol.doubleFaceMinOffsetM,
                          offset <= tol.doubleFaceMaxOffsetM else { continue }
                    // Footprints must overlap (majority of the shorter side), on a common
                    // in-plane axis — two faces of one wall span the same run.
                    let uAxis = up.cross(a.normal).normalized()
                    let ea = extent(a, along: uAxis), eb = extent(b, along: uAxis)
                    let overlap = min(ea.max, eb.max) - max(ea.min, eb.min)
                    let minSpan = min(ea.max - ea.min, eb.max - eb.min)
                    guard minSpan > 0, overlap >= 0.5 * minSpan else { continue }
                    // Keep the larger side's facing; flip the minority so the combined
                    // area-weighted normal stays clean instead of cancelling.
                    let flip = a.area >= b.area ? b : a
                    let keepFaces = (a.area >= b.area ? a : b).faces
                    let flipped = flip.faces.map { f in
                        MeshFace(centroid: f.centroid, normal: f.normal * -1, area: f.area,
                                 corners: f.corners, classification: f.classification)
                    }
                    frags[i] = stats(keepFaces + flipped)
                    thickness[i] = offset
                    alive[j] = false
                    changed = true
                    break outer
                }
            }
        }
        var out: [(faces: [MeshFace], thickness: Double?)] = []
        for i in 0..<frags.count where alive[i] { out.append((frags[i].faces, thickness[i])) }
        return out
    }

    // MARK: - Clustering helpers

    private func clusterByHeight(_ faces: [MeshFace], up: Vector3) -> [[MeshFace]] {
        guard !faces.isEmpty else { return [] }
        let sorted = faces.sorted { $0.centroid.dot(up) < $1.centroid.dot(up) }
        var clusters: [[MeshFace]] = []
        var current: [MeshFace] = [sorted[0]]
        let gap = 0.30 // meters
        for f in sorted.dropFirst() {
            if f.centroid.dot(up) - current.last!.centroid.dot(up) <= gap {
                current.append(f)
            } else {
                clusters.append(current); current = [f]
            }
        }
        clusters.append(current)
        return clusters
    }

    /// Group vertical faces by BOTH normal direction AND plane offset, so a wall and
    /// a parallel box face (same direction, different plane) don't merge.
    private func clusterByDirection(_ faces: [MeshFace], up: Vector3) -> [[MeshFace]] {
        guard !faces.isEmpty else { return [] }
        let bucket = tol.wallDirectionBucketDeg * .pi / 180
        var clusters: [(dir: Vector3, offset: Double, faces: [MeshFace])] = []
        for f in faces {
            let hn = horizontalNormal(f.normal, up: up)
            let offset = f.centroid.dot(hn)
            if let idx = clusters.firstIndex(where: {
                angleBetween($0.dir, hn) <= bucket && abs($0.offset - offset) <= tol.planeOffsetTolerance
            }) {
                clusters[idx].faces.append(f)
            } else {
                clusters.append((hn, offset, [f]))
            }
        }
        return clusters.map { $0.faces }
    }

    private func horizontalNormal(_ n: Vector3, up: Vector3) -> Vector3 {
        (n - up * n.dot(up)).normalized()
    }

    private func angleBetween(_ a: Vector3, _ b: Vector3) -> Double {
        let d = max(-1.0, min(1.0, a.dot(b)))
        return acos(d)
    }

    private func totalArea(_ faces: [MeshFace]) -> Double { faces.reduce(0) { $0 + $1.area } }

    private func meanHeight(_ faces: [MeshFace], _ up: Vector3) -> Double {
        guard !faces.isEmpty else { return 0 }
        return faces.reduce(0) { $0 + $1.centroid.dot(up) } / Double(faces.count)
    }

    private func makePlane(_ faces: [MeshFace], kind: DetectedPlane.Kind) -> DetectedPlane {
        var area = 0.0
        var point = Vector3.zero
        var normal = Vector3.zero
        var corners: [Vector3] = []
        for f in faces {
            area += f.area
            point = point + f.centroid * f.area
            normal = normal + f.normal * f.area
            corners.append(contentsOf: f.corners)
        }
        if area > 0 { point = point * (1.0 / area) }
        return DetectedPlane(kind: kind, point: point, normal: normal.normalized(),
                             area: area, corners: corners)
    }
}

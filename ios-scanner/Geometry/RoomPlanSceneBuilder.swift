import Foundation

/// Maps an Apple RoomPlan capture (as the framework-free `CapturedRoomDTO`) into a
/// normalized `.scanpkg` `Scene`: meters, right-handed, **Z-up**, X along the main
/// wall, Y outward, origin at the bottom-left of the main wall. Pure/deterministic
/// and unit-testable off-device — it never imports RoomPlan/ARKit.
///
/// This is the interior pipeline that replaces the room-box `PlaneDetector` +
/// `SurfaceBuilder`: RoomPlan already gives clean parametric walls, floor, windows,
/// doors and objects, so we do **not** fabricate ceilings/second-walls or flatten
/// away openings. Windows/doors become `openings[]` (CP-0001).
public struct RoomPlanSceneBuilder {

    public enum BuildError: Error, CustomStringConvertible {
        case noWalls
        public var description: String {
            "El escaneo RoomPlan no detectó ninguna pared para normalizar la escena."
        }
    }

    public var wallThicknessM: Double
    /// In-plane slack (m) when deciding which wall hosts an opening.
    public var hostMargin: Double = 0.30

    public init(wallThicknessM: Double = 0.10) { self.wallThicknessM = wallThicknessM }

    public func build(from room: CapturedRoomDTO,
                      scanSource: ScanSource = .measured) throws -> Scene {
        let wallsIn = room.walls.filter { $0.dimensions.x > 1e-3 && $0.dimensions.y > 1e-3 }
        guard let mainWall = wallsIn.max(by: { $0.dimensions.x < $1.dimensions.x }) else {
            throw BuildError.noWalls
        }
        let up = room.up.normalized()

        // Export basis: X along the main wall (horizontal), Z up, Y outward.
        let basis = CoordinateNormalizer.makeBasis(
            origin: mainWall.center, wallHorizontal: mainWall.xAxis, up: up)
        let normalizer = CoordinateNormalizer(basis: basis)

        // Shift so the main wall starts at X=0 and the floor (or wall bottom) sits at Z=0.
        let mainWallExp = mainWall.worldCorners.map(normalizer.point)
        let xWallMin = mainWallExp.map(\.x).min() ?? 0
        let floorEl = room.floors.max(by: { $0.dimensions.x * $0.dimensions.y
                                            < $1.dimensions.x * $1.dimensions.y })
        let zFloor: Double
        if let f = floorEl {
            let fe = f.worldCorners.map(normalizer.point)
            zFloor = fe.isEmpty ? 0 : fe.map(\.z).reduce(0, +) / Double(fe.count)
        } else {
            zFloor = mainWallExp.map(\.z).min() ?? 0
        }
        let shift = Vector3(xWallMin, 0, zFloor)

        func toExport(_ world: Vector3) -> Vector3 { normalizer.point(world) - shift }
        func dirExport(_ world: Vector3) -> Vector3 { normalizer.direction(world) }

        // MARK: Surfaces (floors + walls). No fabricated ceiling — RoomPlan doesn't model one.
        // Emit EVERY floor (a MultiRoom fusion carries one per room), largest first so the
        // primary keeps the stable id "floor" and extras become "floor_2", "floor_3", …
        var surfaces: [Surface] = []
        let floorsValid = room.floors
            .filter { $0.dimensions.x > 1e-3 && $0.dimensions.y > 1e-3 }
            .sorted { $0.dimensions.x * $0.dimensions.y > $1.dimensions.x * $1.dimensions.y }
        for (i, f) in floorsValid.enumerated() {
            let id = i == 0 ? "floor" : "floor_\(i + 1)"
            surfaces.append(makeFloor(f, id: id, toExport: toExport, source: scanSource))
        }
        // Main wall first, then the rest by descending width, so ids are stable.
        let orderedWalls = wallsIn.sorted { $0.dimensions.x > $1.dimensions.x }
        var wallSurfaces: [Surface] = []
        for (i, w) in orderedWalls.enumerated() {
            let id = i == 0 ? "wall_main" : "wall_\(i + 1)"
            let s = makeWall(w, id: id, toExport: toExport, dirExport: dirExport, source: scanSource)
            wallSurfaces.append(s)
        }
        surfaces.append(contentsOf: wallSurfaces)

        // MARK: Openings (windows / doors / openings) hosted on walls.
        var openings: [Opening] = []
        var counters: [OpeningType: Int] = [:]
        let openingInputs: [(CapturedRoomDTO.Element, OpeningType)] =
            room.windows.map { ($0, .window) }
            + room.doors.map { ($0, .door) }
            + room.openings.map { ($0, .opening) }
        for (el, kind) in openingInputs {
            guard el.dimensions.x > 1e-3, el.dimensions.y > 1e-3 else { continue }
            let cornersExp = el.worldCorners.map(toExport)
            let centerExp = toExport(el.center)
            guard let host = resolveHost(centerExport: centerExp, walls: wallSurfaces) else { continue }
            let (origin, width, height) = extents(cornersExp, u: host.uAxis, v: host.vAxis, n: host.normal)
            let n = counters[kind, default: 0] + 1
            counters[kind] = n
            openings.append(Opening(
                id: String(format: "\(kind.rawValue)_%03d", n),
                type: kind, hostSurfaceId: host.id, originM: origin,
                normal: host.normal, uAxis: host.uAxis, vAxis: host.vAxis,
                widthM: max(width, 1e-3), heightM: max(height, 1e-3),
                source: scanSource, confidence: el.confidence))
        }

        // MARK: Objects (furniture/cabinet proxies). Oriented boxes (RoomPlan gives each
        // object its own rotation, e.g. a cabinet against an angled wall) tagged with the
        // RoomPlan category (e.g. "storage", "table") so downstream consumers can tell
        // proxies apart; falls back to "unknown_box" only when the category is empty.
        var objects: [ProxyObject] = []
        for (i, o) in room.objects.enumerated() {
            guard o.dimensions.x > 0.05, o.dimensions.y > 0.05, o.dimensions.z > 0.05 else { continue }
            objects.append(ProxyObject(
                id: String(format: "proxy_%03d", i + 1),
                type: objectType(from: o.category),
                centerM: toExport(o.center),
                xAxis: dirExport(o.xAxis).normalized(),
                yAxis: dirExport(o.yAxis).normalized(),
                zAxis: dirExport(o.zAxis).normalized(),
                dimensionsM: o.dimensions, source: scanSource, confidence: o.confidence))
        }

        return Scene(originM: .zero, surfaces: surfaces, objects: objects, openings: openings)
    }

    // MARK: - Helpers

    private func extents(_ corners: [Vector3], u: Vector3, v: Vector3, n: Vector3)
        -> (originM: Vector3, width: Double, height: Double) {
        let us = corners.map { $0.dot(u) }
        let vs = corners.map { $0.dot(v) }
        let ws = corners.map { $0.dot(n) }
        let uMin = us.min() ?? 0, uMax = us.max() ?? 0
        let vMin = vs.min() ?? 0, vMax = vs.max() ?? 0
        let w = ws.isEmpty ? 0 : ws.reduce(0, +) / Double(ws.count)
        let origin = u * uMin + v * vMin + n * w
        return (origin, uMax - uMin, vMax - vMin)
    }

    private func makeWall(_ e: CapturedRoomDTO.Element, id: String,
                          toExport: (Vector3) -> Vector3, dirExport: (Vector3) -> Vector3,
                          source: ScanSource) -> Surface {
        let rawNormal = dirExport(e.zAxis).normalized()
        let vAxis = Vector3.unitZ                          // vertical (walls are upright)
        let uAxis = vAxis.cross(rawNormal).normalized()    // horizontal in-plane axis
        // Recompute the stored normal from the axes so cross(uAxis,vAxis)==normal EXACTLY
        // (real captures give a slightly tilted rawNormal; this projects it horizontal).
        let normalExp = uAxis.cross(vAxis).normalized()
        let corners = e.worldCorners.map(toExport)
        let (origin, width, height) = extents(corners, u: uAxis, v: vAxis, n: normalExp)
        return Surface(id: id, type: .wall, originM: origin, normal: normalExp,
                       uAxis: uAxis, vAxis: vAxis,
                       widthM: max(width, 1e-3), heightM: max(height, 1e-3),
                       thicknessM: wallThicknessM, source: source,
                       confidence: clampConfidence(e.confidence),
                       polygonM: e.polygonWorld?.map(toExport))   // CP-0005: non-rectangular outline
    }

    private func makeFloor(_ e: CapturedRoomDTO.Element, id: String,
                           toExport: (Vector3) -> Vector3, source: ScanSource) -> Surface {
        let corners = e.worldCorners.map(toExport)
        let (origin, width, height) = extents(corners, u: .unitX, v: .unitY, n: .unitZ)
        return Surface(id: id, type: .floor, originM: origin, normal: .unitZ,
                       uAxis: .unitX, vAxis: .unitY,
                       widthM: max(width, 1e-3), heightM: max(height, 1e-3),
                       thicknessM: 0, source: source, confidence: clampConfidence(e.confidence),
                       polygonM: e.polygonWorld?.map(toExport))   // CP-0005: non-rectangular outline
    }

    /// The wall whose plane best hosts an opening: prefer a wall that contains the
    /// opening centroid within its in-plane bounds (+`hostMargin`), then the smallest
    /// perpendicular distance. Returns nil only when there are no walls.
    private func resolveHost(centerExport c: Vector3, walls: [Surface]) -> Surface? {
        var best: Surface?
        var bestScore = Double.greatestFiniteMagnitude
        for w in walls {
            let rel = c - w.originM
            let uu = rel.dot(w.uAxis), vv = rel.dot(w.vAxis)
            let perp = abs(rel.dot(w.normal))
            let inBounds = uu >= -hostMargin && uu <= w.widthM + hostMargin
                        && vv >= -hostMargin && vv <= w.heightM + hostMargin
            let score = perp + (inBounds ? 0 : 5.0)   // heavy penalty for out-of-face
            if score < bestScore { bestScore = score; best = w }
        }
        return best
    }

    /// RoomPlan's `Object.Category` description (e.g. "storage", "chair", "table") passed
    /// through as the schema's free-form `object.type`; only falls back to "unknown_box"
    /// when the category is blank (defensively strips any associated-value suffix).
    private func objectType(from category: String) -> String {
        let base = category.split(separator: "(", maxSplits: 1).first.map(String.init) ?? category
        let trimmed = base.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "unknown_box" : trimmed
    }

    private func clampConfidence(_ c: Double) -> Double { min(1.0, max(0.0, c)) }
}

#if canImport(RoomPlan)
import Foundation
import RoomPlan
import simd

/// Device-only bridge: converts Apple RoomPlan's `CapturedRoom` into the framework-free
/// `CapturedRoomDTO` consumed by the pure `RoomPlanSceneBuilder`. This is the ONLY file
/// that imports RoomPlan/simd on the geometry side, keeping the mapper unit-testable
/// off-device.
///
/// RoomPlan transforms are in the ARKit world frame (right-handed, Y-up, gravity
/// aligned). For each surface/object the transform columns are: 0 = width axis,
/// 1 = height axis, 2 = normal, 3 = center.
enum RoomPlanCaptureAdapter {

    static func dto(from room: CapturedRoom) -> CapturedRoomDTO {
        CapturedRoomDTO(
            walls: room.walls.map { element($0, kind: .wall) },
            floors: room.floors.map { element($0, kind: .floor) },
            windows: room.windows.map { element($0, kind: .window) },
            doors: room.doors.map { element($0, kind: .door) },
            openings: room.openings.map { element($0, kind: .opening) },
            objects: room.objects.map(object),
            up: Vector3(0, 1, 0))
    }

    /// Map the fused MultiRoom result (`CapturedStructure`, iOS 17) into one DTO. Its
    /// surfaces are already de-duplicated and aligned across rooms by `StructureBuilder`,
    /// so this is the same straight element mapping as a single room.
    static func dto(from structure: CapturedStructure) -> CapturedRoomDTO {
        CapturedRoomDTO(
            walls: structure.walls.map { element($0, kind: .wall) },
            floors: structure.floors.map { element($0, kind: .floor) },
            windows: structure.windows.map { element($0, kind: .window) },
            doors: structure.doors.map { element($0, kind: .door) },
            openings: structure.openings.map { element($0, kind: .opening) },
            objects: structure.objects.map(object),
            up: Vector3(0, 1, 0))
    }

    private static func element(_ s: CapturedRoom.Surface,
                                kind: CapturedRoomDTO.SurfaceKind) -> CapturedRoomDTO.Element {
        let t = s.transform
        // Only floors/walls carry a true outline (CP-0005 scope); openings stay rectangular.
        let polygon = (kind == .wall || kind == .floor) ? nonRectPolygon(s) : nil
        return CapturedRoomDTO.Element(
            id: s.identifier.uuidString, kind: kind,
            center: vec(t.columns.3),
            xAxis: vec(t.columns.0).normalized(),
            yAxis: vec(t.columns.1).normalized(),
            zAxis: vec(t.columns.2).normalized(),
            dimensions: vec(s.dimensions),
            confidence: confidence(s.confidence),
            polygonWorld: polygon)
    }

    /// RoomPlan's `polygonCorners` (iOS 17, local plane coords) → world-space ring, but
    /// ONLY when the surface is meaningfully non-rectangular. A rectangle fills its
    /// bounding box (poly area ≈ width·height); a triangle ≈ 0.5, an L ≈ 0.75. Keeping the
    /// polygon only for the departing cases leaves the 95% rectangular surfaces on the
    /// proven rectangle path and keeps packages byte-clean. Returns `nil` otherwise.
    private static func nonRectPolygon(_ s: CapturedRoom.Surface) -> [Vector3]? {
        let corners = s.polygonCorners
        guard corners.count >= 3 else { return nil }
        var cross: Float = 0                    // shoelace in the surface plane (x,y in-plane)
        for i in 0..<corners.count {
            let p = corners[i], q = corners[(i + 1) % corners.count]
            cross += p.x * q.y - q.x * p.y
        }
        let polyArea = abs(cross) * 0.5
        let bboxArea = s.dimensions.x * s.dimensions.y
        guard bboxArea > 1e-4, polyArea < 0.98 * bboxArea else { return nil }
        let t = s.transform
        return corners.map { c in
            let w = t * SIMD4<Float>(c.x, c.y, c.z, 1)
            return Vector3(Double(w.x), Double(w.y), Double(w.z))
        }
    }

    private static func object(_ o: CapturedRoom.Object) -> CapturedRoomDTO.ObjectDTO {
        let t = o.transform
        return CapturedRoomDTO.ObjectDTO(
            id: o.identifier.uuidString, category: String(describing: o.category),
            center: vec(t.columns.3),
            xAxis: vec(t.columns.0).normalized(),
            yAxis: vec(t.columns.1).normalized(),
            zAxis: vec(t.columns.2).normalized(),
            dimensions: vec(o.dimensions),
            confidence: confidence(o.confidence))
    }

    private static func vec(_ c: SIMD4<Float>) -> Vector3 { Vector3(Double(c.x), Double(c.y), Double(c.z)) }
    private static func vec(_ c: SIMD3<Float>) -> Vector3 { Vector3(Double(c.x), Double(c.y), Double(c.z)) }

    private static func confidence(_ c: CapturedRoom.Confidence) -> Double {
        switch c {
        case .high: return 0.9
        case .medium: return 0.6
        case .low: return 0.3
        @unknown default: return 0.5
        }
    }
}

/// Fuses several `CapturedRoom`s captured in one shared coordinate frame into a single
/// framework-free `CapturedRoomDTO`, using Apple's MultiRoom **`StructureBuilder`**
/// (WWDC23, iOS 17) to de-duplicate walls at shared boundaries and align the rooms. If
/// Apple's fusion throws, it degrades to the pure `MultiRoomAssembler` (plain
/// concatenation — still valid because the rooms share the ARSession's world frame).
///
/// Device-only (imports RoomPlan). Callers pass the rooms accumulated across capture
/// sessions that kept the same `ARSession` alive (`stop(pauseARSession: false)`).
enum RoomStructureFuser {

    static func fusedDTO(from rooms: [CapturedRoom]) async -> CapturedRoomDTO {
        guard rooms.count > 1 else {
            return rooms.first.map(RoomPlanCaptureAdapter.dto) ?? CapturedRoomDTO()
        }
        do {
            let builder = StructureBuilder(options: [.beautifyObjects])
            let structure = try await builder.capturedStructure(from: rooms)
            return RoomPlanCaptureAdapter.dto(from: structure)
        } catch {
            return MultiRoomAssembler.combine(rooms.map(RoomPlanCaptureAdapter.dto))
        }
    }

    /// Best-effort export of RoomPlan's OWN polished USDZ (parametric walls, doors and
    /// windows with thickness) for a nice local 3D preview. Not part of the `.scanpkg`
    /// and never uploaded — preview only. Returns whether the file was written.
    static func exportUSDZ(from rooms: [CapturedRoom], to url: URL) async -> Bool {
        guard !rooms.isEmpty else { return false }
        do {
            if rooms.count == 1 {
                try rooms[0].export(to: url)
            } else {
                let structure = try await StructureBuilder(options: [.beautifyObjects])
                    .capturedStructure(from: rooms)
                try structure.export(to: url)
            }
            return true
        } catch {
            return false
        }
    }
}
#endif

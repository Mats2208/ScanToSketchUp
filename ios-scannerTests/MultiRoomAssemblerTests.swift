import Testing
import Foundation
@testable import ScanToSketchUp

/// `MultiRoomAssembler` fuses several RoomPlan captures — taken in one shared
/// coordinate frame (a live `ARSession` kept alive between rooms) — into a single
/// `CapturedRoomDTO`. These tests pin the pure concatenation contract: element counts,
/// unique ids, preserved geometry, and that the existing `RoomPlanSceneBuilder` maps the
/// combined DTO into a coherent multi-room `Scene`. All off-device (no RoomPlan import).
@Suite("MultiRoom assembly")
struct MultiRoomAssemblerTests {

    /// A minimal one-wall + floor room at a given translation (shared world frame).
    private func room(id: String, offsetX: Double, wallWidth: Double = 4.0) -> CapturedRoomDTO {
        let X = Vector3.unitX, Y = Vector3.unitY, Z = Vector3.unitZ
        let t = Vector3(offsetX, 0, 0)
        let wall = CapturedRoomDTO.Element(
            id: "\(id)_w", kind: .wall, center: Vector3(2, 1.25, 0) + t,
            xAxis: X, yAxis: Y, zAxis: Z, dimensions: Vector3(wallWidth, 2.5, 0.1), confidence: 0.9)
        let floor = CapturedRoomDTO.Element(
            id: "\(id)_f", kind: .floor, center: Vector3(2, 0, 1.5) + t,
            xAxis: X, yAxis: Z, zAxis: Y, dimensions: Vector3(wallWidth, 3, 0), confidence: 0.9)
        return CapturedRoomDTO(walls: [wall], floors: [floor], up: Vector3(0, 1, 0))
    }

    @Test func combinesElementsFromEveryRoom() {
        let combined = MultiRoomAssembler.combine([room(id: "a", offsetX: 0),
                                                   room(id: "b", offsetX: 10)])
        #expect(combined.walls.count == 2)
        #expect(combined.floors.count == 2)
        #expect(combined.up.distance(to: Vector3(0, 1, 0)) < 1e-9)
    }

    @Test func namespacesIdsSoTheyStayUnique() {
        // Two rooms could each carry a wall called the same thing; after combine, ids
        // must be globally unique so downstream (opening host resolution, JSON) is stable.
        let a = room(id: "same", offsetX: 0)
        let b = room(id: "same", offsetX: 10)
        let combined = MultiRoomAssembler.combine([a, b])
        let ids = combined.walls.map(\.id) + combined.floors.map(\.id)
        #expect(Set(ids).count == ids.count)              // all unique
    }

    @Test func preservesGeometryUnchanged() {
        // Combining must not move anything — same world frame, just concatenation.
        let a = room(id: "a", offsetX: 0)
        let b = room(id: "b", offsetX: 10)
        let combined = MultiRoomAssembler.combine([a, b])
        let centers = combined.walls.map(\.center.x).sorted()
        #expect(abs(centers[0] - 2.0) < 1e-9)             // room a wall at x=2
        #expect(abs(centers[1] - 12.0) < 1e-9)            // room b wall at x=12
    }

    @Test func singleRoomIsReturnedUnchanged() {
        // One room must pass through with its ids intact (keeps the existing single-room
        // path — and its tests — untouched).
        let a = room(id: "solo", offsetX: 0)
        let combined = MultiRoomAssembler.combine([a])
        #expect(combined == a)
    }

    @Test func emptyInputYieldsEmptyDTO() {
        let combined = MultiRoomAssembler.combine([])
        #expect(combined.walls.isEmpty)
        #expect(combined.floors.isEmpty)
    }

    @Test func builderMapsCombinedRoomsIntoOneScene() throws {
        // End-to-end over the pure pipeline: two rooms → one Scene whose walls come from
        // both. Proves MultiRoom fusion feeds the existing builder with no changes.
        let combined = MultiRoomAssembler.combine([room(id: "a", offsetX: 0),
                                                   room(id: "b", offsetX: 10, wallWidth: 3.0)])
        let scene = try RoomPlanSceneBuilder().build(from: combined)
        let walls = scene.surfaces.filter { $0.type == .wall }
        #expect(walls.count == 2)
        // The 4.0 m wall is the main wall; the 3.0 m one survives as a second wall.
        let widths = walls.map(\.widthM).sorted()
        #expect(abs(widths[0] - 3.0) < 1e-6)
        #expect(abs(widths[1] - 4.0) < 1e-6)
    }

    @Test func emitsOneFloorSurfacePerRoom() throws {
        // A fused two-room space has a floor per room — the builder must emit BOTH (the
        // primary keeps id "floor", extras get "floor_2"), not collapse to the largest.
        let combined = MultiRoomAssembler.combine([room(id: "a", offsetX: 0),
                                                   room(id: "b", offsetX: 10)])
        let scene = try RoomPlanSceneBuilder().build(from: combined)
        let floors = scene.surfaces.filter { $0.type == .floor }
        #expect(floors.count == 2)
        #expect(Set(floors.map(\.id)) == ["floor", "floor_2"])
    }
}

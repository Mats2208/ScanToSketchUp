import Testing
import Foundation
@testable import ScanToSketchUp

/// Builds a framework-free `CapturedRoomDTO` that mimics what RoomPlan returns for a
/// simple room, optionally rotated (yaw θ about world-up) and translated — so the
/// tests prove the mapper recovers real dimensions regardless of capture pose.
private enum RoomFixture {

    /// Rotate about world Y (up) by θ, then translate. Axes rotate only.
    static func rot(_ v: Vector3, _ theta: Double) -> Vector3 {
        Vector3(v.x * cos(theta) + v.z * sin(theta), v.y, -v.x * sin(theta) + v.z * cos(theta))
    }

    static func element(id: String, kind: CapturedRoomDTO.SurfaceKind, center: Vector3,
                        xAxis: Vector3, yAxis: Vector3, zAxis: Vector3, dims: Vector3,
                        theta: Double, t: Vector3, conf: Double = 0.9) -> CapturedRoomDTO.Element {
        CapturedRoomDTO.Element(
            id: id, kind: kind, center: rot(center, theta) + t,
            xAxis: rot(xAxis, theta), yAxis: rot(yAxis, theta), zAxis: rot(zAxis, theta),
            dimensions: dims, confidence: conf)
    }

    static func object(id: String, category: String, center: Vector3,
                       xAxis: Vector3, yAxis: Vector3, zAxis: Vector3, dims: Vector3,
                       theta: Double, t: Vector3, conf: Double = 0.9) -> CapturedRoomDTO.ObjectDTO {
        CapturedRoomDTO.ObjectDTO(
            id: id, category: category, center: rot(center, theta) + t,
            xAxis: rot(xAxis, theta), yAxis: rot(yAxis, theta), zAxis: rot(zAxis, theta),
            dimensions: dims, confidence: conf)
    }

    /// Room in RoomPlan world (Y-up): main wall 4.0×2.5 in the z=0 plane (normal +Z),
    /// a window 1.0×1.0 on it, a perpendicular wall 3.0×2.5 at x=0 (normal +X), and a
    /// floor 4.0×3.0 on the ground (normal +Y).
    static func room(theta: Double = 0, t: Vector3 = .zero,
                     objects: [CapturedRoomDTO.ObjectDTO] = []) -> CapturedRoomDTO {
        let X = Vector3.unitX, Y = Vector3.unitY, Z = Vector3.unitZ
        let mainWall = element(id: "w0", kind: .wall, center: Vector3(2, 1.25, 0),
                               xAxis: X, yAxis: Y, zAxis: Z, dims: Vector3(4, 2.5, 0.1),
                               theta: theta, t: t)
        let window = element(id: "win0", kind: .window, center: Vector3(1.2, 1.3, 0),
                             xAxis: X, yAxis: Y, zAxis: Z, dims: Vector3(1, 1, 0.1),
                             theta: theta, t: t)
        // Perpendicular wall at x=0: width dir is +Z, normal is +X.
        let sideWall = element(id: "w1", kind: .wall, center: Vector3(0, 1.25, 1.5),
                               xAxis: Z, yAxis: Y, zAxis: X, dims: Vector3(3, 2.5, 0.1),
                               theta: theta, t: t)
        // Floor: width dir +X, "height" dir +Z, normal +Y.
        let floor = element(id: "f0", kind: .floor, center: Vector3(2, 0, 1.5),
                            xAxis: X, yAxis: Z, zAxis: Y, dims: Vector3(4, 3, 0),
                            theta: theta, t: t)
        return CapturedRoomDTO(walls: [mainWall, sideWall], floors: [floor],
                               windows: [window], objects: objects, up: Vector3(0, 1, 0))
    }
}

@Suite("RoomPlan scene building")
struct RoomPlanSceneBuilderTests {

    private func byId(_ scene: Scene) -> [String: Surface] {
        Dictionary(uniqueKeysWithValues: scene.surfaces.map { ($0.id, $0) })
    }

    @Test func recoversRoomDimensions() throws {
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room())
        let s = byId(scene)

        let main = s["wall_main"]!
        #expect(abs(main.widthM - 4.0) < 1e-6)
        #expect(abs(main.heightM - 2.5) < 1e-6)
        #expect(main.originM.length < 1e-6)                    // bottom-left at origin
        #expect(main.uAxis.distance(to: .unitX) < 1e-6)
        #expect(main.vAxis.distance(to: .unitZ) < 1e-6)

        let side = s["wall_2"]!
        #expect(abs(side.widthM - 3.0) < 1e-6)
        #expect(abs(side.heightM - 2.5) < 1e-6)
        #expect(abs(main.normal.dot(side.normal)) < 1e-6)      // corner: perpendicular walls

        let floor = s["floor"]!
        #expect(abs(floor.widthM - 4.0) < 1e-6)
        #expect(abs(floor.heightM - 3.0) < 1e-6)
        #expect(floor.normal.distance(to: .unitZ) < 1e-6)

        // No fabricated ceiling — RoomPlan doesn't model one.
        #expect(!scene.surfaces.contains { $0.type == .ceiling })
    }

    @Test func windowBecomesOpeningHostedOnMainWall() throws {
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room())
        #expect(scene.openings.count == 1)
        let win = scene.openings[0]
        #expect(win.type == .window)
        #expect(win.hostSurfaceId == "wall_main")
        #expect(abs(win.widthM - 1.0) < 1e-6)
        #expect(abs(win.heightM - 1.0) < 1e-6)
        // Sits on the wall: origin (0.7, 0, 0.8) in the main-wall basis.
        #expect(win.originM.distance(to: Vector3(0.7, 0, 0.8)) < 1e-6)
        // Right-handed rectangle, coplanar with its host wall's normal.
        #expect(win.uAxis.cross(win.vAxis).distance(to: win.normal) < 1e-9)
    }

    @Test func producedAxesAreOrthonormal() throws {
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room())
        for s in scene.surfaces {
            #expect(s.uAxis.isUnit())
            #expect(s.vAxis.isUnit())
            #expect(s.normal.isUnit())
            #expect(s.uAxis.cross(s.vAxis).distance(to: s.normal) < 1e-9)
        }
        for o in scene.openings {
            #expect(o.uAxis.cross(o.vAxis).distance(to: o.normal) < 1e-9)
        }
    }

    @Test func dimensionsSurviveArbitraryPose() throws {
        // A real capture is never axis-aligned. Recover the SAME dimensions under a
        // yaw + translation of the whole room.
        let scene = try RoomPlanSceneBuilder().build(
            from: RoomFixture.room(theta: 0.9, t: Vector3(5, 0, -3)))
        let s = byId(scene)
        #expect(abs(s["wall_main"]!.widthM - 4.0) < 1e-6)
        #expect(abs(s["wall_main"]!.heightM - 2.5) < 1e-6)
        #expect(abs(s["wall_2"]!.widthM - 3.0) < 1e-6)
        #expect(abs(s["floor"]!.widthM - 4.0) < 1e-6)
        #expect(abs(s["floor"]!.heightM - 3.0) < 1e-6)
        #expect(scene.openings.count == 1)
        #expect(abs(scene.openings[0].widthM - 1.0) < 1e-6)
        #expect(scene.openings[0].hostSurfaceId == "wall_main")
    }

    @Test func objectsBecomeCategorizedOrientedProxies() throws {
        // A cabinet ("storage") rotated 90° about its own vertical axis, sitting away
        // from the walls, still up-axis-aligned (not axis-aligned to the room).
        let X = Vector3.unitX, Y = Vector3.unitY, Z = Vector3.unitZ
        let cabinet = RoomFixture.object(id: "obj0", category: "storage", center: Vector3(1.0, 0.5, 0.5),
                                         xAxis: Z, yAxis: X, zAxis: Y, dims: Vector3(0.6, 1.0, 0.4),
                                         theta: 0, t: .zero)
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room(objects: [cabinet]))
        #expect(scene.objects.count == 1)
        let proxy = scene.objects[0]
        #expect(proxy.id == "proxy_001")
        #expect(proxy.type == "storage")
        // Dimensions pass through untouched (no more world-aligned bbox flattening).
        #expect(abs(proxy.dimensionsM.x - 0.6) < 1e-9)
        #expect(abs(proxy.dimensionsM.y - 1.0) < 1e-9)
        #expect(abs(proxy.dimensionsM.z - 0.4) < 1e-9)
        // Orientation is preserved (rotated axes, not unitX/unitY/unitZ).
        #expect(proxy.xAxis.cross(proxy.yAxis).distance(to: proxy.zAxis) < 1e-9)
        #expect(proxy.xAxis.isUnit() && proxy.yAxis.isUnit() && proxy.zAxis.isUnit())
    }

    @Test func objectOrientationSurvivesArbitraryPose() throws {
        let X = Vector3.unitX, Y = Vector3.unitY, Z = Vector3.unitZ
        let chair = RoomFixture.object(id: "obj0", category: "chair", center: Vector3(1.0, 0.4, 0.5),
                                       xAxis: X, yAxis: Y, zAxis: Z, dims: Vector3(0.5, 0.9, 0.5),
                                       theta: 0.9, t: Vector3(5, 0, -3))
        let scene = try RoomPlanSceneBuilder().build(
            from: RoomFixture.room(theta: 0.9, t: Vector3(5, 0, -3), objects: [chair]))
        #expect(scene.objects.count == 1)
        let proxy = scene.objects[0]
        #expect(proxy.type == "chair")
        #expect(abs(proxy.dimensionsM.x - 0.5) < 1e-9)
        #expect(abs(proxy.dimensionsM.y - 0.9) < 1e-9)
        #expect(abs(proxy.dimensionsM.z - 0.5) < 1e-9)
        #expect(proxy.xAxis.cross(proxy.yAxis).distance(to: proxy.zAxis) < 1e-9)
    }

    @Test func blankCategoryFallsBackToUnknownBox() throws {
        let X = Vector3.unitX, Y = Vector3.unitY, Z = Vector3.unitZ
        let mystery = RoomFixture.object(id: "obj0", category: "", center: Vector3(1.0, 0.4, 0.5),
                                         xAxis: X, yAxis: Y, zAxis: Z, dims: Vector3(0.5, 0.9, 0.5),
                                         theta: 0, t: .zero)
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room(objects: [mystery]))
        #expect(scene.objects[0].type == "unknown_box")
    }

    @Test func tinyObjectsAreFilteredOut() throws {
        let X = Vector3.unitX, Y = Vector3.unitY, Z = Vector3.unitZ
        let speck = RoomFixture.object(id: "obj0", category: "storage", center: Vector3(1.0, 0.4, 0.5),
                                       xAxis: X, yAxis: Y, zAxis: Z, dims: Vector3(0.01, 0.9, 0.5),
                                       theta: 0, t: .zero)
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room(objects: [speck]))
        #expect(scene.objects.isEmpty)
    }

    @Test func noWallsThrows() {
        let empty = CapturedRoomDTO(walls: [], floors: [], windows: [])
        #expect(throws: RoomPlanSceneBuilder.BuildError.self) {
            _ = try RoomPlanSceneBuilder().build(from: empty)
        }
    }

    @Test func emptyOpeningsAreOmittedFromJSON() throws {
        // A scene with no openings must not emit an "openings" key (keeps 0.1.0 valid).
        let plain = Scene(surfaces: [], objects: [])
        let json = String(data: try SceneJSONEncoder.scene(plain), encoding: .utf8)!
        #expect(!json.contains("openings"))
    }

    @Test func presentOpeningsAreEncoded() throws {
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room())
        let json = String(data: try SceneJSONEncoder.scene(scene), encoding: .utf8)!
        #expect(json.contains("openings"))
        #expect(json.contains("wall_main"))
    }

    @Test func openingsShipInExportAtCurrentContract() throws {
        // The contract now includes openings (0.1.1, CP-0001), surface.polygonM
        // (0.1.2, CP-0005) and object_model.usdz (0.1.3, CP-0004). A built package
        // must emit openings into scene.json.
        #expect(ScanPkg.formatVersion == "0.1.3")
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room())
        #expect(!scene.openings.isEmpty)
        let builder = ScanPackageBuilder(
            manifest: Manifest(scanId: "s", projectName: "p", createdAt: "2026-07-01"),
            scene: scene, measurements: Measurements(controls: []))
        let sceneJSON = String(data: try builder.members()["scene.json"]!, encoding: .utf8)!
        #expect(sceneJSON.contains("openings"))
        #expect(sceneJSON.contains("window_001"))
    }

    @Test func contractClampStripsOpeningsFromOlderVersions() throws {
        // The version guard still protects consumers: a scene tagged with a pre-0.1.1
        // formatVersion must not emit openings even if it carries them.
        var old = try RoomPlanSceneBuilder().build(from: RoomFixture.room())
        old.formatVersion = "0.1.0"
        #expect(!old.openings.isEmpty)
        let clamped = ScanPackageBuilder.contractClamped(old)
        #expect(clamped.openings.isEmpty)
    }

    // MARK: - CP-0005: non-rectangular surfaces (surface.polygonM)

    /// A floor whose `polygonWorld` is a right triangle must arrive as `polygonM` in the
    /// scene frame — same count, and (being a horizontal floor) coplanar after mapping.
    private func triangleFloorDTO() -> CapturedRoomDTO {
        let X = Vector3.unitX, Y = Vector3.unitY, Z = Vector3.unitZ
        let mainWall = CapturedRoomDTO.Element(
            id: "w0", kind: .wall, center: Vector3(2, 1.25, 0),
            xAxis: X, yAxis: Y, zAxis: Z, dimensions: Vector3(4, 2.5, 0.1), confidence: 0.9)
        // Right triangle (fills half its 4×3 bbox) on the ground plane (y = 0).
        let floor = CapturedRoomDTO.Element(
            id: "f0", kind: .floor, center: Vector3(2, 0, 1.5),
            xAxis: X, yAxis: Z, zAxis: Y, dimensions: Vector3(4, 3, 0),
            confidence: 0.9, polygonWorld: [Vector3(0, 0, 0), Vector3(4, 0, 0), Vector3(0, 0, 3)])
        return CapturedRoomDTO(walls: [mainWall], floors: [floor], up: Y)
    }

    @Test func nonRectangularFloorCarriesPolygonInSceneFrame() throws {
        let scene = try RoomPlanSceneBuilder().build(from: triangleFloorDTO())
        let f = scene.surfaces.first { $0.type == .floor }!
        let poly = try #require(f.polygonM)
        #expect(poly.count == 3)                       // triangle survives (not flattened to 4 corners)
        let zs = poly.map(\.z)
        #expect((zs.max()! - zs.min()!) < 1e-6)        // horizontal floor → coplanar after mapping
    }

    @Test func rectangularFloorOmitsPolygonM() throws {
        // The standard rectangular fixture floor carries no polygon → nil, and the key is
        // omitted from JSON (keeps packages byte-clean and 0.1.1-shaped).
        let scene = try RoomPlanSceneBuilder().build(from: RoomFixture.room())
        #expect(scene.surfaces.first { $0.type == .floor }?.polygonM == nil)
        let json = String(data: try SceneJSONEncoder.scene(scene), encoding: .utf8)!
        #expect(!json.contains("polygonM"))
    }

    @Test func polygonMShipsAtCurrentContractAndClampsBelow012() throws {
        var scene = try RoomPlanSceneBuilder().build(from: triangleFloorDTO())
        #expect(scene.formatVersion == "0.1.3")
        let shipped = String(data: try SceneJSONEncoder.scene(ScanPackageBuilder.contractClamped(scene)),
                             encoding: .utf8)!
        #expect(shipped.contains("polygonM"))

        // A scene tagged with a pre-0.1.2 version must not emit polygonM.
        scene.formatVersion = "0.1.1"
        let clamped = ScanPackageBuilder.contractClamped(scene)
        #expect(clamped.surfaces.allSatisfy { $0.polygonM == nil })
    }
}

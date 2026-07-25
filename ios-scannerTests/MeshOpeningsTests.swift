import Testing
import Foundation
@testable import ScanToSketchUp

/// Synthetic mesh factory for the rewritten mesh pipeline: walls with holes,
/// multiple walls, and classified furniture. World here is ARKit-like (Y-up);
/// the wall under test lies on the XZ… actually on the plane y-forward like the
/// detector expects: X along the wall, Y outward from the wall, Z up is EXPORT
/// space — in WORLD space (Y-up) we build the wall on the XY-plane with normal +Z.
private enum MeshWorld {

    /// Densely triangulated vertical wall on the world plane z=0 (normal +Z, up +Y),
    /// skipping any cell fully inside one of the `holes` rectangles (x0,y0,w,h in
    /// wall-local meters from the bottom-left corner).
    static func wallFaces(width: Double, height: Double, cell: Double = 0.1,
                          holes: [(x: Double, y: Double, w: Double, h: Double)] = [],
                          classification: UInt8? = nil) -> [MeshFace] {
        var faces: [MeshFace] = []
        let nu = Int((width / cell).rounded())
        let nv = Int((height / cell).rounded())
        for i in 0..<nu {
            for j in 0..<nv {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let y0 = Double(j) * cell, y1 = y0 + cell
                let inHole = holes.contains { h in
                    x0 >= h.x && x1 <= h.x + h.w && y0 >= h.y && y1 <= h.y + h.h
                }
                if inHole { continue }
                let a = Vector3(x0, y0, 0), b = Vector3(x1, y0, 0)
                let c = Vector3(x1, y1, 0), d = Vector3(x0, y1, 0)
                faces.append(tri(a, b, c, normal: Vector3(0, 0, 1), klass: classification))
                faces.append(tri(a, c, d, normal: Vector3(0, 0, 1), klass: classification))
            }
        }
        return faces
    }

    /// Horizontal floor at y=0 spanning the wall width × `depth` toward +Z.
    static func floorFaces(width: Double, depth: Double, cell: Double = 0.1) -> [MeshFace] {
        var faces: [MeshFace] = []
        let nu = Int((width / cell).rounded())
        let nv = Int((depth / cell).rounded())
        for i in 0..<nu {
            for j in 0..<nv {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let z0 = Double(j) * cell, z1 = z0 + cell
                let a = Vector3(x0, 0, z0), b = Vector3(x1, 0, z0)
                let c = Vector3(x1, 0, z1), d = Vector3(x0, 0, z1)
                faces.append(tri(a, b, c, normal: Vector3(0, 1, 0)))
                faces.append(tri(a, c, d, normal: Vector3(0, 1, 0)))
            }
        }
        return faces
    }

    /// A dense axis-aligned box (six subdivided faces), optionally classified.
    static func boxFaces(center: Vector3, dims: Vector3, cell: Double = 0.06,
                         classification: UInt8? = nil) -> [MeshFace] {
        let h = Vector3(dims.x / 2, dims.y / 2, dims.z / 2)
        var faces: [MeshFace] = []
        func addFace(origin: Vector3, e1: Vector3, e2: Vector3, normal: Vector3) {
            let n1 = max(1, Int((e1.length / cell).rounded(.up)))
            let n2 = max(1, Int((e2.length / cell).rounded(.up)))
            for i in 0..<n1 {
                for j in 0..<n2 {
                    let p0 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j) / Double(n2))
                    let p1 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j) / Double(n2))
                    let p2 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                    let p3 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                    faces.append(tri(p0, p1, p2, normal: normal, klass: classification))
                    faces.append(tri(p0, p2, p3, normal: normal, klass: classification))
                }
            }
        }
        let c = center
        let ex = Vector3(dims.x, 0, 0), ey = Vector3(0, dims.y, 0), ez = Vector3(0, 0, dims.z)
        addFace(origin: c + Vector3(-h.x, -h.y, -h.z), e1: ex, e2: ey, normal: Vector3(0, 0, -1))
        addFace(origin: c + Vector3(-h.x, -h.y, h.z), e1: ex, e2: ey, normal: Vector3(0, 0, 1))
        addFace(origin: c + Vector3(-h.x, -h.y, -h.z), e1: ex, e2: ez, normal: Vector3(0, -1, 0))
        addFace(origin: c + Vector3(-h.x, h.y, -h.z), e1: ex, e2: ez, normal: Vector3(0, 1, 0))
        addFace(origin: c + Vector3(-h.x, -h.y, -h.z), e1: ey, e2: ez, normal: Vector3(-1, 0, 0))
        addFace(origin: c + Vector3(h.x, -h.y, -h.z), e1: ey, e2: ez, normal: Vector3(1, 0, 0))
        return faces
    }

    static func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, normal: Vector3,
                    klass: UInt8? = nil) -> MeshFace {
        let area = (b - a).cross(c - a).length * 0.5
        return MeshFace(centroid: (a + b + c) * (1.0 / 3.0), normal: normal, area: area,
                        corners: [a, b, c], classification: klass)
    }

    static func scene(_ faces: [MeshFace]) throws -> ScanToSketchUp.Scene {
        let sample = MeshSample(faces: faces, up: Vector3(0, 1, 0))
        let result = PlaneDetector().detect(sample)
        return try SurfaceBuilder().build(from: result, up: sample.up)
    }
}

@Suite("Mesh openings (hole detection)")
struct MeshOpeningsTests {

    @Test func windowHoleBecomesOpening() throws {
        // 6×2.7m wall with a 1.5×1.4m hole at (2.0, 1.0) — window-sized, enclosed.
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7,
                                        holes: [(x: 2.0, y: 1.0, w: 1.5, h: 1.4)])
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.0)
        let scene = try MeshWorld.scene(faces)

        #expect(scene.openings.count == 1)
        let w = try #require(scene.openings.first)
        #expect(w.type == .window)
        #expect(w.hostSurfaceId == "wall_main")
        #expect(abs(w.widthM - 1.5) < 0.25)
        #expect(abs(w.heightM - 1.4) < 0.25)
    }

    @Test func floorTouchingHoleBecomesDoor() throws {
        // Hole from the floor up: 0.9×2.1m at x=1.0 → door.
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7,
                                        holes: [(x: 1.0, y: 0.0, w: 0.9, h: 2.1)])
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.0)
        let scene = try MeshWorld.scene(faces)

        #expect(scene.openings.count == 1)
        let d = try #require(scene.openings.first)
        #expect(d.type == .door)
    }

    @Test func unscannedEdgeIsNotAnOpening() throws {
        // Hole bleeding off the RIGHT border (unscanned corner) must NOT be an opening.
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7,
                                        holes: [(x: 4.5, y: 1.0, w: 1.5, h: 1.7)])
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.0)
        let scene = try MeshWorld.scene(faces)
        #expect(scene.openings.isEmpty)
    }

    @Test func intactWallHasNoOpenings() throws {
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7)
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.0)
        let scene = try MeshWorld.scene(faces)
        #expect(scene.openings.isEmpty)
    }

    @Test func mostlyUnscannedWallIsNotAGiantDoor() throws {
        // A hole covering most of the wall (enclosed, doesn't touch any border) must
        // be rejected — the wall was barely scanned, not "there's a door here".
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7,
                                        holes: [(x: 0.5, y: 0.1, w: 5.0, h: 2.5)])
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.0)
        let scene = try MeshWorld.scene(faces)
        #expect(scene.openings.isEmpty)
    }
}

@Suite("Mesh multi-wall & furniture segmentation")
struct MeshSegmentationTests {

    @Test func emitsMoreThanTwoWalls() throws {
        // Main wall + two returns at both ends (like scanning into both corners).
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7)
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.0)
        // Left return: plane x=0, normal +X, 1.5m deep.
        for f in MeshWorld.wallFaces(width: 1.5, height: 2.7) {
            faces.append(MeshFace(
                centroid: Vector3(0, f.centroid.y, f.centroid.x),
                normal: Vector3(1, 0, 0), area: f.area,
                corners: f.corners.map { Vector3(0, $0.y, $0.x) }))
        }
        // Right return: plane x=6, normal -X, 1.2m deep.
        for f in MeshWorld.wallFaces(width: 1.2, height: 2.7) {
            faces.append(MeshFace(
                centroid: Vector3(6, f.centroid.y, f.centroid.x),
                normal: Vector3(-1, 0, 0), area: f.area,
                corners: f.corners.map { Vector3(6, $0.y, $0.x) }))
        }
        let scene = try MeshWorld.scene(faces)
        let walls = scene.surfaces.filter { $0.type == .wall }
        #expect(walls.count == 3)
        #expect(walls.contains { $0.id == "wall_main" })
    }

    @Test func disconnectedCoplanarPatchesDoNotFuseIntoOneWall() throws {
        // Two 1.5m-wide wall patches at the SAME orientation+offset, 3.5m apart with
        // nothing scanned between them (as if the scan wandered from one room's wall
        // into a parallel wall in another room). Must NOT become one 6.5m "wall".
        var faces = MeshWorld.wallFaces(width: 1.5, height: 2.7)
        let farPatch = MeshWorld.wallFaces(width: 1.5, height: 2.7).map { f in
            MeshFace(centroid: f.centroid + Vector3(5.0, 0, 0), normal: f.normal,
                     area: f.area, corners: f.corners.map { $0 + Vector3(5.0, 0, 0) })
        }
        faces += farPatch
        faces += MeshWorld.floorFaces(width: 6.5, depth: 2.0)
        let scene = try MeshWorld.scene(faces)

        let walls = scene.surfaces.filter { $0.type == .wall }
        #expect(walls.allSatisfy { $0.widthM < 2.0 })
        #expect(walls.count >= 2)
    }

    @Test func classifiedFurnitureSplitsFromUnclassified() throws {
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7)
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.5)
        // Two ADJACENT boxes in front of the wall: a table (class 4) touching an
        // unclassified box. Same voxel neighborhood — only the class split separates them.
        faces += MeshWorld.boxFaces(center: Vector3(2.0, 0.4, 0.6),
                                    dims: Vector3(1.0, 0.8, 0.6), classification: 4)
        faces += MeshWorld.boxFaces(center: Vector3(3.05, 0.4, 0.6),
                                    dims: Vector3(1.0, 0.8, 0.6), classification: nil)
        let scene = try MeshWorld.scene(faces)
        #expect(scene.objects.count >= 2)
        #expect(scene.objects.contains { $0.type == "table" })
    }

    @Test func windowClassifiedFacesDoNotFillTheHole() throws {
        // Glass returns ON the wall plane, classified as window (6): without the
        // class-aware exclusion they would fill the hole and kill the opening.
        var faces = MeshWorld.wallFaces(width: 6.0, height: 2.7,
                                        holes: [(x: 2.0, y: 1.0, w: 1.5, h: 1.4)])
        faces += MeshWorld.wallFaces(width: 1.5, height: 1.4, classification: 6)
            .map { f in
                MeshFace(centroid: f.centroid + Vector3(2.0, 1.0, 0), normal: f.normal,
                         area: f.area, corners: f.corners.map { $0 + Vector3(2.0, 1.0, 0) },
                         classification: f.classification)
            }
        faces += MeshWorld.floorFaces(width: 6.0, depth: 2.0)
        let scene = try MeshWorld.scene(faces)

        #expect(scene.openings.count == 1)
        let w = try #require(scene.openings.first)
        #expect(w.type == .window)
        // Classified evidence inside the hole raises confidence.
        #expect(w.confidence > 0.8)
    }
}

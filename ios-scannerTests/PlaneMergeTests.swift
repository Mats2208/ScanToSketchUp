import Testing
import Foundation
@testable import ScanToSketchUp

/// F1 regression tests: coplanar wall-fragment merging, percentile floor anchoring
/// and percentile extents. World is ARKit-like (Y-up); walls under test lie on the
/// plane z=0 with normal +Z unless noted.
private enum F1World {

    static func wallFaces(width: Double, height: Double, cell: Double = 0.1,
                          offsetX: Double = 0, offsetZ: Double = 0,
                          normal: Vector3 = Vector3(0, 0, 1),
                          yawDeg: Double = 0) -> [MeshFace] {
        var faces: [MeshFace] = []
        let nu = Int((width / cell).rounded())
        let nv = Int((height / cell).rounded())
        let yaw = yawDeg * .pi / 180
        // In-plane axes for a wall whose normal is `normal` rotated by yaw around Y.
        let n = Vector3(normal.x * cos(yaw) + normal.z * sin(yaw), 0,
                        -normal.x * sin(yaw) + normal.z * cos(yaw)).normalized()
        let uAxis = Vector3(0, 1, 0).cross(n).normalized()
        for i in 0..<nu {
            for j in 0..<nv {
                let u0 = Double(i) * cell, u1 = u0 + cell
                let y0 = Double(j) * cell, y1 = y0 + cell
                func p(_ u: Double, _ y: Double) -> Vector3 {
                    uAxis * (u + offsetX) + Vector3(0, y, 0) + n * offsetZ
                }
                let a = p(u0, y0), b = p(u1, y0), c = p(u1, y1), d = p(u0, y1)
                faces.append(tri(a, b, c, normal: n))
                faces.append(tri(a, c, d, normal: n))
            }
        }
        return faces
    }

    static func floorFaces(width: Double, depth: Double, cell: Double = 0.1,
                           heightAt: (Double, Double) -> Double = { _, _ in 0 }) -> [MeshFace] {
        var faces: [MeshFace] = []
        let nu = Int((width / cell).rounded())
        let nv = Int((depth / cell).rounded())
        for i in 0..<nu {
            for j in 0..<nv {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let z0 = Double(j) * cell, z1 = z0 + cell
                func p(_ x: Double, _ z: Double) -> Vector3 { Vector3(x, heightAt(x, z), z) }
                let a = p(x0, z0), b = p(x1, z0), c = p(x1, z1), d = p(x0, z1)
                faces.append(tri(a, b, c, normal: Vector3(0, 1, 0)))
                faces.append(tri(a, c, d, normal: Vector3(0, 1, 0)))
            }
        }
        return faces
    }

    static func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, normal: Vector3) -> MeshFace {
        let area = (b - a).cross(c - a).length * 0.5
        return MeshFace(centroid: (a + b + c) * (1.0 / 3.0), normal: normal, area: area,
                        corners: [a, b, c])
    }

    static func detect(_ faces: [MeshFace]) -> PlaneDetector.Result {
        PlaneDetector().detect(MeshSample(faces: faces, up: Vector3(0, 1, 0)))
    }

    static func scene(_ faces: [MeshFace]) throws -> ScanToSketchUp.Scene {
        let sample = MeshSample(faces: faces, up: Vector3(0, 1, 0))
        let result = PlaneDetector().detect(sample)
        return try SurfaceBuilder().build(from: result, up: sample.up)
    }
}

@Suite("Coplanar wall merging (F1)")
struct PlaneMergeTests {

    @Test func splitWallFragmentsMergeIntoOne() {
        // One physical wall as two fragments with slightly divergent normals (7°) and
        // a small overlap in u — the greedy bucketing scenario from the field scan.
        var faces = F1World.wallFaces(width: 3.0, height: 2.7)
        faces += F1World.wallFaces(width: 3.0, height: 2.7, offsetX: 2.9, yawDeg: 7)
        faces += F1World.floorFaces(width: 6.0, depth: 2.0)
        let result = F1World.detect(faces)
        #expect(result.walls.count == 1)
        // Combined area ≈ sum of both fragments (each 3.0 × 2.7).
        #expect(abs((result.walls.first?.area ?? 0) - 2 * 3.0 * 2.7) < 1.0)
    }

    @Test func perpendicularWallsDoNotMerge() {
        var faces = F1World.wallFaces(width: 3.0, height: 2.7)
        // Perpendicular return wall (normal +X): plane x=0, spans z 0..2.
        for f in F1World.wallFaces(width: 2.0, height: 2.7) {
            faces.append(MeshFace(
                centroid: Vector3(0, f.centroid.y, f.centroid.x),
                normal: Vector3(1, 0, 0), area: f.area,
                corners: f.corners.map { Vector3(0, $0.y, $0.x) }))
        }
        faces += F1World.floorFaces(width: 3.0, depth: 2.0)
        let result = F1World.detect(faces)
        #expect(result.walls.count == 2)
    }

    @Test func parallelWallsHalfMeterApartDoNotMerge() {
        // Two parallel same-facing walls 0.5m apart (offset > wallMergeOffsetM 0.2).
        var faces = F1World.wallFaces(width: 3.0, height: 2.7, offsetZ: 0)
        faces += F1World.wallFaces(width: 3.0, height: 2.7, offsetZ: 0.5)
        faces += F1World.floorFaces(width: 3.0, depth: 2.0)
        let result = F1World.detect(faces)
        #expect(result.walls.count == 2)
    }

    @Test func oppositeFacingWallSidesPairIntoOneThickWall() throws {
        // Both faces of one physical wall, seen from both sides on an exterior/orbit
        // scan: SAME footprint, opposite normals, 0.1m apart. They must collapse to ONE
        // wall carrying the measured 0.1m thickness — not two paper-thin duplicates.
        // The back face reuses the front's x/y corners (same footprint), shifted +0.1 in
        // z with a flipped normal — F1World's helper would otherwise mirror u.
        let front = F1World.wallFaces(width: 3.0, height: 2.7)   // normal +Z at z=0
        let back = front.map { f in
            MeshFace(centroid: f.centroid + Vector3(0, 0, 0.1), normal: Vector3(0, 0, -1),
                     area: f.area, corners: f.corners.map { $0 + Vector3(0, 0, 0.1) })
        }
        var faces = front + back
        faces += F1World.floorFaces(width: 3.0, depth: 2.0)
        let result = F1World.detect(faces)
        #expect(result.walls.count == 1)
        #expect(abs((result.walls.first?.thicknessM ?? 0) - 0.1) < 0.03)
        let scene = try F1World.scene(faces)
        let wall = try #require(scene.surfaces.first { $0.id == "wall_main" })
        #expect(abs(wall.thicknessM - 0.1) < 0.03)
    }

    @Test func chainOfThreeFragmentsCollapsesToOne() {
        var faces = F1World.wallFaces(width: 2.0, height: 2.7)
        faces += F1World.wallFaces(width: 2.0, height: 2.7, offsetX: 2.2, yawDeg: 6)
        faces += F1World.wallFaces(width: 2.0, height: 2.7, offsetX: 4.4, yawDeg: -6)
        faces += F1World.floorFaces(width: 6.5, depth: 2.0)
        let result = F1World.detect(faces)
        #expect(result.walls.count == 1)
    }

    @Test func smallFragmentsSurviveViaMerge() {
        // Two 0.7m² fragments (0.7×1.0m starting at y=1.0): each below minWallArea
        // (1.0) — only their merge clears the filter.
        func fragment(offsetX: Double) -> [MeshFace] {
            F1World.wallFaces(width: 0.7, height: 1.2, offsetX: offsetX).map { f in
                MeshFace(centroid: f.centroid + Vector3(0, 1.0, 0), normal: f.normal,
                         area: f.area, corners: f.corners.map { $0 + Vector3(0, 1.0, 0) })
            }
        }
        var faces = fragment(offsetX: 0)
        faces += fragment(offsetX: 0.75)
        faces += F1World.floorFaces(width: 2.0, depth: 2.0)
        let result = F1World.detect(faces)
        #expect(result.walls.count == 1)
    }
}

@Suite("Floor anchoring & robust extents (F1)")
struct FloorAnchorTests {

    @Test func unevenTerrainAnchorsToLowGround() throws {
        // Outdoor-like: 20% of the floor dips to -0.15m; wall base sits at -0.12m.
        var faces = F1World.floorFaces(width: 6.0, depth: 3.0) { x, _ in
            x < 1.2 ? -0.15 : 0.0
        }
        faces += F1World.wallFaces(width: 6.0, height: 2.7).map { f in
            MeshFace(centroid: f.centroid + Vector3(0, -0.12, 0), normal: f.normal,
                     area: f.area, corners: f.corners.map { $0 + Vector3(0, -0.12, 0) })
        }
        let scene = try F1World.scene(faces)
        // Invariant: no wall origin below z=0 (within tolerance).
        for wall in scene.surfaces where wall.type == .wall {
            #expect(wall.originM.z >= -0.02)
        }
    }

    @Test func flatInteriorFloorStaysAtZero() throws {
        var faces = F1World.floorFaces(width: 4.0, depth: 2.0)
        faces += F1World.wallFaces(width: 4.0, height: 2.5)
        let scene = try F1World.scene(faces)
        let wall = try #require(scene.surfaces.first { $0.id == "wall_main" })
        #expect(abs(wall.originM.z) < 0.03)
        let floor = try #require(scene.surfaces.first { $0.type == .floor })
        #expect(abs(floor.originM.z) < 0.03)
    }

    @Test func outlierCornersDoNotStretchWall() throws {
        // A 4.0m wall plus 4 stray triangles 2m past its right edge (<1% of faces):
        // percentile extents must keep width close to 4.0, not 6.0.
        var faces = F1World.wallFaces(width: 4.0, height: 2.5, cell: 0.05)
        for k in 0..<4 {
            let x = 6.0 + Double(k) * 0.01
            faces.append(F1World.tri(Vector3(x, 1.0, 0), Vector3(x + 0.02, 1.0, 0),
                                     Vector3(x, 1.02, 0), normal: Vector3(0, 0, 1)))
        }
        faces += F1World.floorFaces(width: 4.0, depth: 2.0)
        let scene = try F1World.scene(faces)
        let wall = try #require(scene.surfaces.first { $0.id == "wall_main" })
        #expect(wall.widthM < 4.3)
    }
}

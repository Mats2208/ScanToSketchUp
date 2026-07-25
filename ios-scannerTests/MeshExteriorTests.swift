import Testing
import Foundation
@testable import ScanToSketchUp

/// Regression tests for the exterior/orbit mesh failure modes surfaced by Mateo's
/// "Pared exterior" scan: one physical wall coming out as two paper-thin duplicates
/// (double-faced capture), walls stretched to roof height, and a roof edge fabricated
/// into a floating ceiling. World is ARKit-like (Y-up).
private enum ExtWorld {

    static func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, normal: Vector3) -> MeshFace {
        let area = (b - a).cross(c - a).length * 0.5
        return MeshFace(centroid: (a + b + c) * (1.0 / 3.0), normal: normal, area: area,
                        corners: [a, b, c])
    }

    /// A vertical wall panel on plane `z = atZ`, spanning x∈[x0,x0+width], y∈[0,height],
    /// with the given (unit) normal. `cell` controls tessellation density.
    static func wall(width: Double, height: Double, x0: Double = 0, atZ: Double = 0,
                     normal: Vector3, cell: Double = 0.1) -> [MeshFace] {
        var faces: [MeshFace] = []
        let nu = max(1, Int((width / cell).rounded()))
        let nv = max(1, Int((height / cell).rounded()))
        for i in 0..<nu {
            for j in 0..<nv {
                let x0i = x0 + Double(i) * cell, x1 = x0 + Double(i + 1) * cell
                let y0 = Double(j) * cell, y1 = y0 + cell
                func p(_ x: Double, _ y: Double) -> Vector3 { Vector3(x, y, atZ) }
                let a = p(x0i, y0), b = p(x1, y0), c = p(x1, y1), d = p(x0i, y1)
                faces.append(tri(a, b, c, normal: normal))
                faces.append(tri(a, c, d, normal: normal))
            }
        }
        return faces
    }

    /// A horizontal panel at height `atY`, spanning x∈[0,width], z∈[0,depth], normal `n`.
    static func horizontal(width: Double, depth: Double, atY: Double, normal: Vector3,
                           cell: Double = 0.1) -> [MeshFace] {
        var faces: [MeshFace] = []
        let nu = max(1, Int((width / cell).rounded()))
        let nv = max(1, Int((depth / cell).rounded()))
        for i in 0..<nu {
            for j in 0..<nv {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let z0 = Double(j) * cell, z1 = z0 + cell
                func p(_ x: Double, _ z: Double) -> Vector3 { Vector3(x, atY, z) }
                let a = p(x0, z0), b = p(x1, z0), c = p(x1, z1), d = p(x0, z1)
                faces.append(tri(a, b, c, normal: normal))
                faces.append(tri(a, c, d, normal: normal))
            }
        }
        return faces
    }

    static func detect(_ faces: [MeshFace]) -> PlaneDetector.Result {
        PlaneDetector().detect(MeshSample(faces: faces, up: Vector3(0, 1, 0)))
    }
}

@Suite("Exterior mesh: double-faced walls & thickness")
struct ExteriorDoubleFaceTests {

    @Test func exteriorWallSeenFromBothSidesIsOneWallWithThickness() throws {
        // A 4m wall captured from both sides: outer face at z=0 (facing -Z), inner face
        // at z=0.2 (facing +Z). One physical wall, 0.2m thick.
        var faces = ExtWorld.wall(width: 4.0, height: 2.6, atZ: 0.0, normal: Vector3(0, 0, -1))
        faces += ExtWorld.wall(width: 4.0, height: 2.6, atZ: 0.2, normal: Vector3(0, 0, 1))
        faces += ExtWorld.horizontal(width: 4.0, depth: 2.0, atY: 0, normal: Vector3(0, 1, 0))
        let result = ExtWorld.detect(faces)
        #expect(result.walls.count == 1)
        #expect(abs((result.walls.first?.thicknessM ?? 0) - 0.2) < 0.04)
    }

    @Test func separateParallelWallsStayTwo() {
        // Two walls facing the same way, 0.6m apart (> doubleFaceMaxOffsetM): NOT the two
        // sides of one wall — they must stay two.
        var faces = ExtWorld.wall(width: 4.0, height: 2.6, atZ: 0.0, normal: Vector3(0, 0, 1))
        faces += ExtWorld.wall(width: 4.0, height: 2.6, atZ: 0.6, normal: Vector3(0, 0, 1))
        faces += ExtWorld.horizontal(width: 4.0, depth: 2.0, atY: 0, normal: Vector3(0, 1, 0))
        let result = ExtWorld.detect(faces)
        #expect(result.walls.count == 2)
    }
}

@Suite("Exterior mesh: wall height regularization")
struct WallHeightRegularizationTests {

    /// A footprint whose façades are 2.6m tall plus one wall stretched to 5.0m by the
    /// roof bleeding into its cluster.
    private func result() -> PlaneDetector.Result {
        var faces = ExtWorld.wall(width: 4.0, height: 2.6, atZ: 0.0, normal: Vector3(0, 0, 1))
        faces += ExtWorld.wall(width: 4.0, height: 2.6, atZ: -4.0, normal: Vector3(0, 0, -1))
        // Stretched side wall on plane x=0 (normal +X), spanning z 0..-4, up to 5.0m.
        var tall: [MeshFace] = []
        let cell = 0.1
        for i in 0..<40 {
            for j in 0..<50 {
                let z0 = -Double(i) * cell, z1 = z0 - cell
                let y0 = Double(j) * cell, y1 = y0 + cell
                func p(_ y: Double, _ z: Double) -> Vector3 { Vector3(0, y, z) }
                let a = p(y0, z0), b = p(y0, z1), c = p(y1, z1), d = p(y1, z0)
                tall.append(ExtWorld.tri(a, b, c, normal: Vector3(1, 0, 0)))
                tall.append(ExtWorld.tri(a, c, d, normal: Vector3(1, 0, 0)))
            }
        }
        faces += tall
        faces += ExtWorld.horizontal(width: 4.0, depth: 4.0, atY: 0, normal: Vector3(0, 1, 0))
        return ExtWorld.detect(faces)
    }

    @Test func roofStretchedWallIsClampedToEave() throws {
        let result = self.result()
        // Without clamping the stretched wall keeps its ~5m top…
        var loose = SurfaceBuilder(); loose.heightOutlierRatio = 100
        let unclamped = try loose.build(from: result, up: .unitY)
        #expect(unclamped.surfaces.contains {
            $0.type == .wall && ($0.originM.z + $0.heightM) > 4.5
        })
        // …with the default ratio every wall sits at the ~2.6m eave.
        let clamped = try SurfaceBuilder().build(from: result, up: .unitY)
        #expect(clamped.surfaces.filter { $0.type == .wall }
            .allSatisfy { ($0.originM.z + $0.heightM) < 3.2 })
    }
}

@Suite("Exterior mesh: ghost-wall suppression")
struct GhostWallSuppressionTests {

    /// A wall plane spanning x∈[0,width], y∈[0,height] at z=`atZ`, normal +Z, with an
    /// explicit scanned `area` (decoupled from the bbox so we can make sparse ghosts).
    private func plane(width: Double, height: Double, atZ: Double, area: Double)
        -> PlaneDetector.DetectedPlane {
        PlaneDetector.DetectedPlane(
            kind: .wall, point: Vector3(width / 2, height / 2, atZ), normal: Vector3(0, 0, 1),
            area: area,
            corners: [Vector3(0, 0, atZ), Vector3(width, 0, atZ), Vector3(width, height, atZ),
                      Vector3(0, height, atZ)])
    }

    private func floor() -> PlaneDetector.DetectedPlane {
        PlaneDetector.DetectedPlane(
            kind: .floor, point: .zero, normal: .unitY, area: 20,
            corners: [Vector3(0, 0, 0), Vector3(4, 0, 0), Vector3(4, 0, 4), Vector3(0, 0, 4)])
    }

    /// A perpendicular wall (normal +X) at x=`atX`, spanning depth z∈[z0,z1] and height
    /// y∈[0,height], with explicit scanned `area`.
    private func perpPlane(atX: Double, z0: Double, z1: Double, height: Double, area: Double)
        -> PlaneDetector.DetectedPlane {
        PlaneDetector.DetectedPlane(
            kind: .wall, point: Vector3(atX, height / 2, (z0 + z1) / 2), normal: Vector3(1, 0, 0),
            area: area,
            corners: [Vector3(atX, 0, z0), Vector3(atX, height, z0),
                      Vector3(atX, height, z1), Vector3(atX, 0, z1)])
    }

    @Test func sparseFloatingFinDropped() throws {
        // A sparse fin that corners with nothing (far from the real wall) is a floating
        // phantom — dropped.
        let real = plane(width: 4, height: 2.5, atZ: 0, area: 10)
        let fin = perpPlane(atX: 12, z0: 8, z1: 10, height: 2.5, area: 0.6)  // fill 0.12, far
        let result = PlaneDetector.Result(floor: floor(), walls: [real, fin],
                                          ceiling: nil, proxyFaces: [])
        let scene = try SurfaceBuilder().build(from: result, up: .unitY)
        #expect(scene.surfaces.filter { $0.type == .wall }.count == 1)
    }

    @Test func sparseShadowedGhostDropped() throws {
        // A sparse ghost that DOES corner with a dense wall but is a shadow of a stronger
        // parallel wall 0.4m in front of it → dropped by the shadow vote.
        let real = plane(width: 4, height: 2.5, atZ: 0, area: 10)                 // dense
        let perp = perpPlane(atX: 0, z0: 0, z1: 2, height: 2.5, area: 5)          // dense corner
        let ghost = plane(width: 4, height: 2.5, atZ: 0.4, area: 0.8)             // sparse, shadowed by real
        let result = PlaneDetector.Result(floor: floor(), walls: [real, perp, ghost],
                                          ceiling: nil, proxyFaces: [])
        let scene = try SurfaceBuilder().build(from: result, up: .unitY)
        let ids = Set(scene.surfaces.filter { $0.type == .wall }.map(\.id))
        #expect(ids.count == 2)   // real + perp kept, ghost dropped
    }

    @Test func corroboratedSparseWallSurvives() throws {
        // A sparse wall that corners with a dense wall and is NOT shadowed (like the real
        // laundry-room wall) is corroborated → kept.
        let real = plane(width: 4, height: 2.5, atZ: 0, area: 10)
        let side = perpPlane(atX: 0, z0: 0, z1: 2, height: 2.5, area: 0.6)  // sparse, corners real
        let result = PlaneDetector.Result(floor: floor(), walls: [real, side],
                                          ceiling: nil, proxyFaces: [])
        let scene = try SurfaceBuilder().build(from: result, up: .unitY)
        #expect(scene.surfaces.filter { $0.type == .wall }.count == 2)
    }

    @Test func denseSmallWallNearBigOneSurvives() throws {
        // A small but DENSE wall (fill 0.42, like the real laundry-room wall wall_4) close
        // to a bigger wall must NOT be suppressed — density protects it.
        let big = plane(width: 4, height: 2.5, atZ: 0, area: 10)
        let dense = plane(width: 1.2, height: 2.0, atZ: 0.6, area: 1.0)  // fill 0.42
        let result = PlaneDetector.Result(floor: floor(), walls: [big, dense],
                                          ceiling: nil, proxyFaces: [])
        let scene = try SurfaceBuilder().build(from: result, up: .unitY)
        #expect(scene.surfaces.filter { $0.type == .wall }.count == 2)
    }
}

@Suite("Exterior mesh: ceiling gate")
struct CeilingGateTests {

    @Test func roofSliverIsNotFabricatedIntoCeiling() {
        // Floor 4×4; a thin roof edge (4×0.5, ~12% of the floor) up at y=2.7 facing down.
        var faces = ExtWorld.horizontal(width: 4.0, depth: 4.0, atY: 0, normal: Vector3(0, 1, 0))
        faces += ExtWorld.wall(width: 4.0, height: 2.6, atZ: 0.0, normal: Vector3(0, 0, 1))
        faces += ExtWorld.horizontal(width: 4.0, depth: 0.5, atY: 2.7, normal: Vector3(0, -1, 0))
        let result = ExtWorld.detect(faces)
        #expect(result.ceiling == nil)
    }

    @Test func realCeilingIsKept() {
        // Same floor with a full-footprint ceiling (4×4) → a genuine cieloraso survives.
        var faces = ExtWorld.horizontal(width: 4.0, depth: 4.0, atY: 0, normal: Vector3(0, 1, 0))
        faces += ExtWorld.wall(width: 4.0, height: 2.6, atZ: 0.0, normal: Vector3(0, 0, 1))
        faces += ExtWorld.horizontal(width: 4.0, depth: 4.0, atY: 2.7, normal: Vector3(0, -1, 0))
        let result = ExtWorld.detect(faces)
        #expect(result.ceiling != nil)
    }
}

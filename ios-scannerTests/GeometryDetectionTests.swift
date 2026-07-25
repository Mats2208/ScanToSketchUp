import Testing
import Foundation
@testable import ScanToSketchUp

/// Maps a `Scene` (export frame, Z-up) into a Y-up ARKit-like world with a known
/// yaw θ and translation, samples each surface into triangles, and returns a
/// `MeshSample`. Detection + normalization must recover the original dimensions —
/// proving that scale and orientation survive the ARKit→export round-trip.
private enum WorldMapper {

    // World basis so that export-Z maps to world-Y (world up), with a yaw θ.
    static func axes(theta: Double) -> (ex: Vector3, ey: Vector3, ez: Vector3) {
        let ex = Vector3(cos(theta), 0, sin(theta))
        let ez = Vector3(0, 1, 0)                       // world up
        let ey = ez.cross(ex)                            // = (sinθ, 0, -cosθ)
        return (ex, ey, ez)
    }

    static func sample(_ scene: Scene, theta: Double = 0.7,
                       t: Vector3 = Vector3(3, -1, 2),
                       includeSurfaces: Bool = true,
                       extraFaces: [MeshFace] = []) -> MeshSample {
        let (ex, ey, ez) = axes(theta: theta)
        func toWorld(_ p: Vector3) -> Vector3 { t + ex * p.x + ey * p.y + ez * p.z }
        func dirWorld(_ d: Vector3) -> Vector3 { ex * d.x + ey * d.y + ez * d.z }

        var faces: [MeshFace] = []
        if includeSurfaces {
            for s in scene.surfaces {
                let nu = max(2, Int((s.widthM / 0.5).rounded()))
                let nv = max(2, Int((s.heightM / 0.5).rounded()))
                let worldNormal = dirWorld(s.normal).normalized()
                for i in 0..<nu {
                    for j in 0..<nv {
                        let u0 = Double(i) / Double(nu) * s.widthM
                        let u1 = Double(i + 1) / Double(nu) * s.widthM
                        let v0 = Double(j) / Double(nv) * s.heightM
                        let v1 = Double(j + 1) / Double(nv) * s.heightM
                        func corner(_ u: Double, _ v: Double) -> Vector3 {
                            toWorld(s.originM + s.uAxis * u + s.vAxis * v)
                        }
                        let a = corner(u0, v0), b = corner(u1, v0)
                        let c = corner(u1, v1), d = corner(u0, v1)
                        faces.append(triFace(a, b, c, worldNormal))
                        faces.append(triFace(a, c, d, worldNormal))
                    }
                }
            }
        }
        faces.append(contentsOf: extraFaces.map { f in
            MeshFace(centroid: toWorld(f.centroid), normal: dirWorld(f.normal).normalized(),
                     area: f.area, corners: f.corners.map(toWorld))
        })
        return MeshSample(faces: faces, up: Vector3(0, 1, 0))
    }

    static func triFace(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ normal: Vector3) -> MeshFace {
        let area = (b - a).cross(c - a).length * 0.5
        return MeshFace(centroid: (a + b + c) * (1.0 / 3.0), normal: normal, area: area,
                        corners: [a, b, c])
    }

    /// Build an axis-aligned box (export frame) as a DENSE triangle mesh (each face
    /// subdivided into a grid), mimicking a real LiDAR scan whose triangles fill the
    /// surface — so voxel clustering connects it like real data.
    static func boxFaces(center: Vector3, dims: Vector3, cell: Double = 0.06) -> [MeshFace] {
        let h = Vector3(dims.x / 2, dims.y / 2, dims.z / 2)
        var faces: [MeshFace] = []

        // A rectangular face defined by an origin corner and two edge vectors.
        func addFace(origin: Vector3, e1: Vector3, e2: Vector3, normal: Vector3) {
            let n1 = max(1, Int((e1.length / cell).rounded(.up)))
            let n2 = max(1, Int((e2.length / cell).rounded(.up)))
            for i in 0..<n1 {
                for j in 0..<n2 {
                    let p0 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j) / Double(n2))
                    let p1 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j) / Double(n2))
                    let p2 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                    let p3 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                    faces.append(triFace(p0, p1, p2, normal))
                    faces.append(triFace(p0, p2, p3, normal))
                }
            }
        }

        let c = center
        let ex = Vector3(dims.x, 0, 0), ey = Vector3(0, dims.y, 0), ez = Vector3(0, 0, dims.z)
        // 6 faces of the box.
        addFace(origin: c + Vector3(-h.x, -h.y, -h.z), e1: ex, e2: ey, normal: Vector3(0, 0, -1))
        addFace(origin: c + Vector3(-h.x, -h.y, h.z), e1: ex, e2: ey, normal: Vector3(0, 0, 1))
        addFace(origin: c + Vector3(-h.x, -h.y, -h.z), e1: ex, e2: ez, normal: Vector3(0, -1, 0))
        addFace(origin: c + Vector3(-h.x, h.y, -h.z), e1: ex, e2: ez, normal: Vector3(0, 1, 0))
        addFace(origin: c + Vector3(-h.x, -h.y, -h.z), e1: ey, e2: ez, normal: Vector3(-1, 0, 0))
        addFace(origin: c + Vector3(h.x, -h.y, -h.z), e1: ey, e2: ez, normal: Vector3(1, 0, 0))
        return faces
    }
}

@Suite("Plane detection")
struct PlaneDetectorTests {

    @Test func detectsFloorMainAndSecondWall() {
        let sample = WorldMapper.sample(SyntheticScene.wallCorner())
        let result = PlaneDetector().detect(sample)
        #expect(result.floor != nil)
        #expect(result.mainWall != nil)
        #expect(result.secondWall != nil)
        #expect(result.ceiling == nil)
        // The two walls' normals are perpendicular (a corner).
        if let a = result.mainWall?.normal, let b = result.secondWall?.normal {
            #expect(abs(a.dot(b)) < 0.05)
        }
    }

    @Test func singleWallHasNoSecondWall() {
        // A partial scan: only the main wall + floor.
        var scene = SyntheticScene.wallCorner()
        scene.surfaces.removeAll { $0.id == "wall_second" }
        let sample = WorldMapper.sample(scene)
        let result = PlaneDetector().detect(sample)
        #expect(result.floor != nil)
        #expect(result.mainWall != nil)
        #expect(result.secondWall == nil)
    }

    @Test func mainWallIsTheLargestVerticalSurface() {
        let sample = WorldMapper.sample(SyntheticScene.wallCorner())
        let result = PlaneDetector().detect(sample)
        // Main wall (4.0x2.5=10) has more area than the second (2.0x2.5=5).
        #expect((result.mainWall?.area ?? 0) > (result.secondWall?.area ?? 0))
    }
}

@Suite("Surface building (scale & orientation round-trip)")
struct SurfaceBuilderTests {

    private func buildScene(from scene: Scene) throws -> Scene {
        let sample = WorldMapper.sample(scene)
        let result = PlaneDetector().detect(sample)
        return try SurfaceBuilder().build(from: result, up: sample.up)
    }

    @Test func recoversWallCornerDimensions() throws {
        let out = try buildScene(from: SyntheticScene.wallCorner())
        let byId = Dictionary(uniqueKeysWithValues: out.surfaces.map { ($0.id, $0) })

        let main = byId["wall_main"]!
        #expect(abs(main.widthM - 4.0) < 1e-6)
        #expect(abs(main.heightM - 2.5) < 1e-6)
        #expect(main.normal.distance(to: Vector3(0, -1, 0)) < 1e-6)
        #expect(main.uAxis.distance(to: .unitX) < 1e-6)
        #expect(main.vAxis.distance(to: .unitZ) < 1e-6)
        #expect(main.originM.length < 1e-6)

        let second = byId["wall_second"]!
        #expect(abs(second.widthM - 2.0) < 1e-6)
        #expect(abs(second.heightM - 2.5) < 1e-6)
        // Second wall normal is axis-aligned along X and perpendicular to main.
        #expect(abs(abs(second.normal.x) - 1.0) < 1e-6)
        #expect(abs(main.normal.dot(second.normal)) < 1e-6)

        let floor = byId["floor"]!
        #expect(abs(floor.widthM - 4.0) < 1e-6)
        #expect(abs(floor.heightM - 2.0) < 1e-6)
        #expect(floor.normal.distance(to: .unitZ) < 1e-6)
    }

    @Test func producedAxesAreOrthonormal() throws {
        let out = try buildScene(from: SyntheticScene.wallCorner())
        for s in out.surfaces {
            #expect(s.uAxis.isUnit())
            #expect(s.vAxis.isUnit())
            #expect(s.normal.isUnit())
            #expect(s.uAxis.isOrthogonal(to: s.vAxis))
            #expect(s.uAxis.cross(s.vAxis).distance(to: s.normal) < 1e-6)
        }
    }

    @Test func wallAxesStayExactWithTiltedNoisyNormal() throws {
        // Simulate a real capture where the wall normal is slightly tilted off
        // horizontal (noise). The output must still satisfy cross(uAxis,vAxis)==normal
        // EXACTLY, so the SketchUp side gets no ortho warning.
        let floor = PlaneDetector.DetectedPlane(
            kind: .floor, point: .zero, normal: .unitY, area: 8,
            corners: [Vector3(0,0,0), Vector3(4,0,0), Vector3(4,0,2), Vector3(0,0,2)])
        let tilted = Vector3(0, 0.05, 1).normalized()   // ~2.9° off horizontal
        let wall = PlaneDetector.DetectedPlane(
            kind: .wall, point: Vector3(1.5, 1.25, 0), normal: tilted, area: 7.5,
            corners: [Vector3(0,0,0), Vector3(3,0,0), Vector3(3,2.5,0), Vector3(0,2.5,0)])
        let result = PlaneDetector.Result(floor: floor, mainWall: wall, secondWall: nil,
                                          ceiling: nil, proxyFaces: [])
        let scene = try SurfaceBuilder().build(from: result, up: .unitY)
        let w = scene.surfaces.first { $0.id == "wall_main" }!
        #expect(w.uAxis.isUnit())
        #expect(w.vAxis.isUnit())
        #expect(w.normal.isUnit())
        #expect(w.uAxis.cross(w.vAxis).distance(to: w.normal) < 1e-9) // exact invariant
        #expect(abs(w.normal.z) < 1e-9)                                // stored normal is horizontal
    }

    @Test func missingFloorOrWallThrows() {
        var scene = SyntheticScene.wallCorner()
        scene.surfaces.removeAll { $0.type == .floor }
        let sample = WorldMapper.sample(scene)
        let result = PlaneDetector().detect(sample)
        #expect(throws: SurfaceBuilder.BuildError.self) {
            _ = try SurfaceBuilder().build(from: result, up: sample.up)
        }
    }

    @Test func cleanSurfacesProduceNoSpuriousProxy() throws {
        // A scan of only walls/floor/ceiling (no real objects) must NOT invent a
        // room-sized proxy from surface noise.
        var scene = SyntheticScene.wallCorner()
        scene.objects = []
        let out = try buildScene(from: scene)
        #expect(out.objects.isEmpty)
    }

    @Test func reflectionBehindWallIsIgnored() throws {
        // A mirror reflects the room, so the LiDAR sees phantom geometry BEHIND the
        // wall plane. That geometry must not become a proxy. wall_main sits at y=0 with
        // the room on +Y; place a box at y=-0.6 (behind the wall) → expect 0 proxies.
        let ghost = WorldMapper.boxFaces(center: Vector3(2.0, -0.6, 1.2),
                                         dims: Vector3(0.5, 0.5, 0.5))
        let sample = WorldMapper.sample(SyntheticScene.wallCorner(), extraFaces: ghost)
        let result = PlaneDetector().detect(sample)
        let scene = try SurfaceBuilder().build(from: result, up: sample.up)
        #expect(scene.objects.isEmpty)
    }

    @Test func detectsFreestandingProxyBox() throws {
        // A box protruding into the room, away from the walls, becomes a proxy.
        let box = WorldMapper.boxFaces(center: Vector3(2.0, 0.6, 0.5),
                                       dims: Vector3(0.4, 0.4, 1.0))
        let sample = WorldMapper.sample(SyntheticScene.wallCorner(), extraFaces: box)
        let result = PlaneDetector().detect(sample)
        let scene = try SurfaceBuilder().build(from: result, up: sample.up)
        #expect(!scene.objects.isEmpty)
        // The proxy keeps a positive, plausible volume.
        if let p = scene.objects.first {
            #expect(p.dimensionsM.x > 0.1)
            #expect(p.dimensionsM.y > 0.1)
            #expect(p.dimensionsM.z > 0.1)
        }
    }
}

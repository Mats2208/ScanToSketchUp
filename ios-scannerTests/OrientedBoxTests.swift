import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Oriented box fitting (F3)")
struct OrientedBoxTests {

    /// Dense box (six subdivided faces) rotated by `yawDeg` around Z, in export space.
    private func boxFaces(center: Vector3, dims: Vector3, yawDeg: Double,
                          cell: Double = 0.05) -> [MeshFace] {
        let yaw = yawDeg * .pi / 180
        let ex = Vector3(cos(yaw), sin(yaw), 0)
        let ey = Vector3(-sin(yaw), cos(yaw), 0)
        let ez = Vector3.unitZ
        func local(_ p: Vector3) -> Vector3 {
            center + ex * p.x + ey * p.y + ez * p.z
        }
        var faces: [MeshFace] = []
        func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ n: Vector3) {
            let area = (b - a).cross(c - a).length * 0.5
            guard area > 1e-12 else { return }
            faces.append(MeshFace(centroid: (a + b + c) * (1.0 / 3.0),
                                  normal: n, area: area, corners: [a, b, c]))
        }
        let h = Vector3(dims.x / 2, dims.y / 2, dims.z / 2)
        func addFace(origin: Vector3, e1: Vector3, e2: Vector3, n: Vector3) {
            let n1 = max(1, Int((e1.length / cell).rounded(.up)))
            let n2 = max(1, Int((e2.length / cell).rounded(.up)))
            for i in 0..<n1 {
                for j in 0..<n2 {
                    let p0 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j) / Double(n2))
                    let p1 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j) / Double(n2))
                    let p2 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                    let p3 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                    tri(local(p0), local(p1), local(p2), n)
                    tri(local(p0), local(p2), local(p3), n)
                }
            }
        }
        let ex3 = Vector3(dims.x, 0, 0), ey3 = Vector3(0, dims.y, 0), ez3 = Vector3(0, 0, dims.z)
        addFace(origin: Vector3(-h.x, -h.y, -h.z), e1: ex3, e2: ey3, n: ez * -1)
        addFace(origin: Vector3(-h.x, -h.y, h.z), e1: ex3, e2: ey3, n: ez)
        addFace(origin: Vector3(-h.x, -h.y, -h.z), e1: ex3, e2: ez3, n: ey * -1)
        addFace(origin: Vector3(-h.x, h.y, -h.z), e1: ex3, e2: ez3, n: ey)
        addFace(origin: Vector3(-h.x, -h.y, -h.z), e1: ey3, e2: ez3, n: ex * -1)
        addFace(origin: Vector3(h.x, -h.y, -h.z), e1: ey3, e2: ez3, n: ex)
        return faces
    }

    @Test func recoversYawedBoxDimensions() throws {
        let faces = boxFaces(center: Vector3(2, 1, 0.4),
                             dims: Vector3(1.2, 0.6, 0.8), yawDeg: 30)
        let box = try #require(OrientedBoxFitter().fit(faces))
        // Dims within 3cm (sorted horizontal dims — axis order may swap).
        let horizontal = [box.dimensionsM.x, box.dimensionsM.y].sorted()
        #expect(abs(horizontal[0] - 0.6) < 0.03)
        #expect(abs(horizontal[1] - 1.2) < 0.03)
        #expect(abs(box.dimensionsM.z - 0.8) < 0.03)
        // Yaw within 3° (xAxis modulo 90° symmetry).
        let yaw = atan2(box.xAxis.y, box.xAxis.x) * 180 / .pi
        let delta = abs((yaw - 30).truncatingRemainder(dividingBy: 90))
        #expect(min(delta, 90 - delta) < 3)
        // Center recovered.
        #expect(box.centerM.distance(to: Vector3(2, 1, 0.4)) < 0.05)
    }

    @Test func axisAlignedBoxMatchesAABB() throws {
        let faces = boxFaces(center: Vector3(1, 1, 0.5),
                             dims: Vector3(1.0, 0.4, 1.0), yawDeg: 0)
        let box = try #require(OrientedBoxFitter().fit(faces))
        let horizontal = [box.dimensionsM.x, box.dimensionsM.y].sorted()
        #expect(abs(horizontal[0] - 0.4) < 0.02)
        #expect(abs(horizontal[1] - 1.0) < 0.02)
        #expect(abs(box.dimensionsM.z - 1.0) < 0.02)
    }

    @Test func squareFootprintFallsBackToRoomAxis() throws {
        // Square-in-plan object: PCA yaw is noise — must align with the given axis.
        let faces = boxFaces(center: Vector3(0, 0, 0.3),
                             dims: Vector3(0.6, 0.6, 0.6), yawDeg: 17)
        let fallback = Vector3(1, 0, 0)
        let box = try #require(OrientedBoxFitter().fit(faces, fallbackXAxis: fallback))
        #expect(abs(box.xAxis.dot(fallback)) > 0.99)
        // Dims remain sane (diagonal of the square footprint ≤ dims ≤ …): the
        // aligned box of a rotated square is bigger, but never larger than √2·side.
        #expect(box.dimensionsM.x < 0.6 * 1.5)
        #expect(box.dimensionsM.z > 0.55)
    }

    @Test func meshPipelineEmitsOrientedProxy() throws {
        // End-to-end: wall + floor + a yawed table-like box in front → proxy with a
        // non-identity horizontal orientation.
        var faces: [MeshFace] = []
        func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ n: Vector3) -> MeshFace {
            let area = (b - a).cross(c - a).length * 0.5
            return MeshFace(centroid: (a + b + c) * (1.0 / 3.0), normal: n, area: area,
                            corners: [a, b, c])
        }
        // World is Y-up here (detector space): wall on z=0, floor on y=0.
        let cell = 0.1
        for i in 0..<60 { for j in 0..<27 {
            let x0 = Double(i) * cell, x1 = x0 + cell
            let y0 = Double(j) * cell, y1 = y0 + cell
            faces.append(tri(Vector3(x0, y0, 0), Vector3(x1, y0, 0), Vector3(x1, y1, 0), Vector3(0, 0, 1)))
            faces.append(tri(Vector3(x0, y0, 0), Vector3(x1, y1, 0), Vector3(x0, y1, 0), Vector3(0, 0, 1)))
        } }
        for i in 0..<60 { for j in 0..<25 {
            let x0 = Double(i) * cell, x1 = x0 + cell
            let z0 = Double(j) * cell, z1 = z0 + cell
            faces.append(tri(Vector3(x0, 0, z0), Vector3(x1, 0, z0), Vector3(x1, 0, z1), Vector3(0, 1, 0)))
            faces.append(tri(Vector3(x0, 0, z0), Vector3(x1, 0, z1), Vector3(x0, 0, z1), Vector3(0, 1, 0)))
        } }
        // Yawed box in world coords (Y-up): rotate around Y by 25°.
        let yaw = 25.0 * .pi / 180
        let ex = Vector3(cos(yaw), 0, sin(yaw))
        let ez = Vector3(-sin(yaw), 0, cos(yaw))
        let bc = Vector3(3.0, 0.4, 1.2)
        let dims = Vector3(1.2, 0.8, 0.5)   // x along ex, y up, z along ez
        var boxFaces: [MeshFace] = []
        func addQuad(_ origin: Vector3, _ e1: Vector3, _ e2: Vector3, _ n: Vector3) {
            let n1 = max(1, Int((e1.length / 0.05).rounded(.up)))
            let n2 = max(1, Int((e2.length / 0.05).rounded(.up)))
            for i in 0..<n1 { for j in 0..<n2 {
                let p0 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j) / Double(n2))
                let p1 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j) / Double(n2))
                let p2 = origin + e1 * (Double(i + 1) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                let p3 = origin + e1 * (Double(i) / Double(n1)) + e2 * (Double(j + 1) / Double(n2))
                boxFaces.append(tri(p0, p1, p2, n))
                boxFaces.append(tri(p0, p2, p3, n))
            } }
        }
        let hx = ex * (dims.x / 2), hy = Vector3(0, dims.y / 2, 0), hz = ez * (dims.z / 2)
        let o = bc - hx - hy - hz
        addQuad(o, ex * dims.x, Vector3(0, dims.y, 0), ez * -1)
        addQuad(o + ez * dims.z, ex * dims.x, Vector3(0, dims.y, 0), ez)
        addQuad(o, ex * dims.x, ez * dims.z, Vector3(0, -1, 0))
        addQuad(o + Vector3(0, dims.y, 0), ex * dims.x, ez * dims.z, Vector3(0, 1, 0))
        addQuad(o, Vector3(0, dims.y, 0), ez * dims.z, ex * -1)
        addQuad(o + ex * dims.x, Vector3(0, dims.y, 0), ez * dims.z, ex)
        faces += boxFaces

        let sample = MeshSample(faces: faces, up: Vector3(0, 1, 0))
        let result = PlaneDetector().detect(sample)
        let scene = try SurfaceBuilder().build(from: result, up: sample.up)

        let proxy = try #require(scene.objects.first)
        // The proxy's horizontal x-axis is NOT identity (real yaw preserved).
        #expect(abs(abs(proxy.xAxis.dot(.unitX)) - 1.0) > 0.02)
        // Right-handed orthonormal frame.
        #expect(proxy.xAxis.cross(proxy.yAxis).distance(to: proxy.zAxis) < 1e-6)
        // Horizontal dims match the box (sorted).
        let horizontal = [proxy.dimensionsM.x, proxy.dimensionsM.y].sorted()
        #expect(abs(horizontal[0] - 0.5) < 0.1)
        #expect(abs(horizontal[1] - 1.2) < 0.1)
    }
}

import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Mesh decimation (F2)")
struct MeshDecimatorTests {

    /// Dense wall+floor sample, ~cell-sized triangles.
    private func denseSample(cell: Double) -> MeshSample {
        var faces: [MeshFace] = []
        func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ n: Vector3) -> MeshFace {
            let area = (b - a).cross(c - a).length * 0.5
            return MeshFace(centroid: (a + b + c) * (1.0 / 3.0), normal: n, area: area,
                            corners: [a, b, c])
        }
        let nu = Int((6.0 / cell).rounded()), nv = Int((2.7 / cell).rounded())
        for i in 0..<nu {
            for j in 0..<nv {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let y0 = Double(j) * cell, y1 = y0 + cell
                faces.append(tri(Vector3(x0, y0, 0), Vector3(x1, y0, 0), Vector3(x1, y1, 0),
                                 Vector3(0, 0, 1)))
                faces.append(tri(Vector3(x0, y0, 0), Vector3(x1, y1, 0), Vector3(x0, y1, 0),
                                 Vector3(0, 0, 1)))
            }
        }
        let nd = Int((2.0 / cell).rounded())
        for i in 0..<nu {
            for j in 0..<nd {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let z0 = Double(j) * cell, z1 = z0 + cell
                faces.append(tri(Vector3(x0, 0, z0), Vector3(x1, 0, z0), Vector3(x1, 0, z1),
                                 Vector3(0, 1, 0)))
                faces.append(tri(Vector3(x0, 0, z0), Vector3(x1, 0, z1), Vector3(x0, 0, z1),
                                 Vector3(0, 1, 0)))
            }
        }
        return MeshSample(faces: faces, up: Vector3(0, 1, 0))
    }

    @Test func smallSampleIsUntouched() {
        let sample = denseSample(cell: 0.2)
        let out = MeshDecimator().decimate(sample)
        #expect(out.faces.count == sample.faces.count)
    }

    @Test func capIsRespectedAndAreaPreserved() {
        let sample = denseSample(cell: 0.02)   // ~120k faces
        var decimator = MeshDecimator()
        decimator.targetFaceCount = 20_000
        let out = decimator.decimate(sample)

        #expect(out.faces.count <= 20_000)
        let areaIn = sample.faces.reduce(0) { $0 + $1.area }
        let areaOut = out.faces.reduce(0) { $0 + $1.area }
        #expect(abs(areaIn - areaOut) / areaIn < 0.01)
    }

    @Test func detectionSurvivesDecimation() throws {
        let sample = denseSample(cell: 0.03)
        var decimator = MeshDecimator()
        decimator.targetFaceCount = 10_000
        let decimated = decimator.decimate(sample)

        let result = PlaneDetector().detect(decimated)
        let scene = try SurfaceBuilder().build(from: result, up: decimated.up)
        let wall = try #require(scene.surfaces.first { $0.id == "wall_main" })
        #expect(abs(wall.widthM - 6.0) < 0.15)
        #expect(abs(wall.heightM - 2.7) < 0.15)
        #expect(scene.surfaces.contains { $0.type == .floor })
    }

    @Test func openingSurvivesDecimation() throws {
        // Dense wall with a window hole; decimation must not fill or erase it.
        var faces: [MeshFace] = []
        func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ n: Vector3) -> MeshFace {
            let area = (b - a).cross(c - a).length * 0.5
            return MeshFace(centroid: (a + b + c) * (1.0 / 3.0), normal: n, area: area,
                            corners: [a, b, c])
        }
        let cell = 0.03
        let nu = Int((6.0 / cell).rounded()), nv = Int((2.7 / cell).rounded())
        for i in 0..<nu {
            for j in 0..<nv {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let y0 = Double(j) * cell, y1 = y0 + cell
                let inHole = x0 >= 2.0 && x1 <= 3.5 && y0 >= 1.0 && y1 <= 2.4
                if inHole { continue }
                faces.append(tri(Vector3(x0, y0, 0), Vector3(x1, y0, 0), Vector3(x1, y1, 0),
                                 Vector3(0, 0, 1)))
                faces.append(tri(Vector3(x0, y0, 0), Vector3(x1, y1, 0), Vector3(x0, y1, 0),
                                 Vector3(0, 0, 1)))
            }
        }
        let nd = Int((2.0 / cell).rounded())
        for i in 0..<nu {
            for j in 0..<nd {
                let x0 = Double(i) * cell, x1 = x0 + cell
                let z0 = Double(j) * cell, z1 = z0 + cell
                faces.append(tri(Vector3(x0, 0, z0), Vector3(x1, 0, z0), Vector3(x1, 0, z1),
                                 Vector3(0, 1, 0)))
                faces.append(tri(Vector3(x0, 0, z0), Vector3(x1, 0, z1), Vector3(x0, 0, z1),
                                 Vector3(0, 1, 0)))
            }
        }
        var decimator = MeshDecimator()
        decimator.targetFaceCount = 15_000
        let decimated = decimator.decimate(MeshSample(faces: faces, up: Vector3(0, 1, 0)))

        let result = PlaneDetector().detect(decimated)
        let scene = try SurfaceBuilder().build(from: result, up: decimated.up)
        #expect(scene.openings.count == 1)
        let w = try #require(scene.openings.first)
        #expect(w.type == .window)
        #expect(abs(w.widthM - 1.5) < 0.3)
    }
}

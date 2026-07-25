import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Scene serialization")
struct SceneSerializationTests {

    @Test func sceneEncodesExpectedShape() throws {
        let scene = SyntheticScene.wallCorner()
        let data = try SceneJSONEncoder.scene(scene)
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(obj["units"] as? String == "meters")
        #expect(obj["formatVersion"] as? String == ScanPkg.formatVersion)
        let cs = obj["coordinateSystem"] as! [String: Any]
        #expect(cs["zSemantic"] as? String == "up")
        #expect(cs["handedness"] as? String == "right")
        let surfaces = obj["surfaces"] as! [[String: Any]]
        #expect(surfaces.count == 3)
        let objects = obj["objects"] as! [[String: Any]]
        #expect(objects.count == 2)
    }

    @Test func manifestHasRequiredConstants() throws {
        let manifest = Manifest(scanId: UUID().uuidString, projectName: "Test",
                                createdAt: "2026-01-01T12:00:00Z")
        let data = try SceneJSONEncoder.manifest(manifest)
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(obj["format"] as? String == "scanpkg")
        #expect(obj["units"] as? String == "meters")
        #expect(obj["sceneFile"] as? String == "scene.json")
        #expect(obj["meshFile"] as? String == "reference_mesh.ply")
        let gen = obj["generator"] as! [String: Any]
        #expect(gen["version"] as? String == ScanPkg.formatVersion)
    }

    @Test func sceneRoundTripsThroughCodable() throws {
        let scene = SyntheticScene.wallCorner()
        let data = try SceneJSONEncoder.scene(scene)
        let back = try JSONDecoder().decode(Scene.self, from: data)
        #expect(back == scene)
    }
}

@Suite("Coordinate stability of the synthetic scene")
struct SceneStabilityTests {

    @Test func surfaceAxesAreOrthonormalAndRightHanded() {
        for s in SyntheticScene.wallCorner().surfaces {
            #expect(s.uAxis.isUnit())
            #expect(s.vAxis.isUnit())
            #expect(s.normal.isUnit())
            #expect(s.uAxis.isOrthogonal(to: s.vAxis))
            #expect(s.uAxis.cross(s.vAxis).distance(to: s.normal) < 1e-6)
        }
    }

    @Test func mainAndSecondWallsArePerpendicular() {
        let surfaces = SyntheticScene.wallCorner().surfaces
        let main = surfaces.first { $0.id == "wall_main" }!
        let second = surfaces.first { $0.id == "wall_second" }!
        #expect(main.normal.isOrthogonal(to: second.normal))
    }

    @Test func mainWallDimensions() {
        let main = SyntheticScene.wallCorner().surfaces.first { $0.id == "wall_main" }!
        #expect(main.widthM == 4.0)
        #expect(main.heightM == 2.5)
    }
}

@Suite("ScanPackage build + read")
struct PackagingTests {

    private func makeBuilder() -> ScanPackageBuilder {
        ScanPackageBuilder(
            manifest: Manifest(scanId: "11111111-2222-4333-8444-555555555555",
                               projectName: "Sample Wall Corner",
                               createdAt: "2026-01-01T12:00:00Z"),
            scene: SyntheticScene.wallCorner(),
            measurements: SyntheticScene.defaultMeasurements())
    }

    @Test func buildsPackageWithRequiredMembers() throws {
        let members = try makeBuilder().members()
        for required in ScanPackageBuilder.requiredMembers {
            #expect(members[required] != nil, "missing \(required)")
        }
    }

    @Test func writtenPackageIsAReadableZipWithSHA() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let package = try makeBuilder().build(in: tmp)

        #expect(FileManager.default.fileExists(atPath: package.url.path))
        #expect(package.sha256.count == 64)
        #expect(package.byteCount > 0)

        let archive = try Data(contentsOf: package.url)
        let entries = try SimpleZip.entries(from: archive)
        for required in ScanPackageBuilder.requiredMembers {
            #expect(entries[required] != nil, "zip missing \(required)")
        }

        // The scene.json inside the zip decodes back to the same scene.
        let sceneData = entries["scene.json"]!
        let scene = try JSONDecoder().decode(Scene.self, from: sceneData)
        #expect(scene.surfaces.count == 3)

        try? FileManager.default.removeItem(at: tmp)
    }

    @Test func zipCrcRoundTrips() throws {
        let payload = Data("hello scanpkg".utf8)
        let archive = SimpleZip.archive([.init(name: "a.txt", data: payload)])
        let entries = try SimpleZip.entries(from: archive)
        #expect(entries["a.txt"] == payload)
    }

    @Test func plyHeaderIsWellFormed() {
        let ply = PLYExporter.makePLY(from: SyntheticScene.wallCorner())
        let lines = ply.split(separator: "\n")
        #expect(lines.first == "ply")
        #expect(lines.contains("format ascii 1.0"))
        #expect(lines.contains { $0.hasPrefix("element vertex") })
        #expect(lines.contains { $0.hasPrefix("element face") })
    }
}

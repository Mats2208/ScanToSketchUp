import Testing
import Foundation
import CryptoKit
@testable import ScanToSketchUp

/// The download path of a cloud-only scan: `.scanpkg` bytes → `SavedScan` → local
/// project. The builder→importer roundtrip is the contract that makes "en la nube"
/// openable again on device.
@Suite("Scan package importer (cloud download re-hydration)")
struct ScanPackageImporterTests {

    private func packageData(named name: String = "Depto Río",
                             usdz: Data? = nil) throws -> (Data, SavedScan) {
        let scene = SyntheticScene.wallCorner()
        let measurements = SyntheticScene.defaultMeasurements()
        let builder = ScanPackageBuilder(
            manifest: Manifest(scanId: UUID().uuidString, projectName: name,
                               createdAt: "2026-07-16T12:00:00Z"),
            scene: scene, measurements: measurements, objectModelUSDZ: usdz)
        let entries = try builder.members()
            .sorted { $0.key < $1.key }
            .map { SimpleZip.Entry(name: $0.key, data: $0.value) }
        return (SimpleZip.archive(entries), SavedScan(scene: scene, measurements: measurements))
    }

    @Test func builderPackageRoundTripsThroughImporter() throws {
        let (data, original) = try packageData()
        let imported = try ScanPackageImporter.imported(from: data)
        #expect(imported.savedScan == original)
        #expect(imported.projectName == "Depto Río")
        #expect(imported.createdAt != nil)
    }

    @Test func matchingSHA256Passes_andMismatchThrows() throws {
        let (data, _) = try packageData()
        let hex = sha256Hex(data)
        _ = try ScanPackageImporter.imported(from: data, expectedSHA256: hex)
        #expect(throws: ScanPackageImporter.ImportError.self) {
            try ScanPackageImporter.imported(from: data, expectedSHA256: String(repeating: "0", count: 64))
        }
    }

    @Test func missingMembersThrow() throws {
        let onlyScene = SimpleZip.archive([
            SimpleZip.Entry(name: "scene.json",
                            data: try SceneJSONEncoder.scene(SyntheticScene.wallCorner())),
        ])
        #expect(throws: ScanPackageImporter.ImportError.self) {
            try ScanPackageImporter.imported(from: onlyScene)
        }
        #expect(throws: ScanPackageImporter.ImportError.self) {
            try ScanPackageImporter.imported(from: Data("no soy un zip".utf8))
        }
    }

    @Test func adoptDownloadedScanCreatesAnOpenableProject_andIsIdempotent() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("adopt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ProjectStore(fileURL: dir.appendingPathComponent("projects.json"))
        let model = await AppModel(store: store)

        let (data, _) = try packageData()
        let imported = try ScanPackageImporter.imported(from: data)
        let cloudId = UUID()

        let project = await model.adoptDownloadedScan(imported.savedScan, id: cloudId,
                                                      name: "Depto Río", createdAt: nil)
        #expect(project.id == cloudId)               // keeps the cloud ↔ local correlation
        #expect(project.hasScan)                     // opens like any scanned project
        let loaded = await model.loadScan(for: project)
        #expect(loaded == imported.savedScan)        // review/export read the real scene back

        // Re-download: updates in place, never duplicates.
        _ = await model.adoptDownloadedScan(imported.savedScan, id: cloudId,
                                            name: "Depto Río", createdAt: nil)
        let count = await model.projects.filter { $0.id == cloudId }.count
        #expect(count == 1)
    }

    // MARK: - CP-0004: object_model.usdz round-trip

    @Test func usdzMemberShipsAndRoundTrips() throws {
        let usdz = Data("fake-usdz-bytes".utf8)
        let (data, _) = try packageData(usdz: usdz)
        let imported = try ScanPackageImporter.imported(from: data)
        #expect(imported.objectModelUSDZ == usdz)

        // Manifest carries the pointer (same pattern as previewFile).
        let entries = try SimpleZip.entries(from: data)
        let manifest = try JSONDecoder().decode(Manifest.self, from: entries["manifest.json"]!)
        #expect(manifest.objectModelFile == "object_model.usdz")
    }

    @Test func usdzIsVersionGatedBelow013() throws {
        var manifest = Manifest(scanId: UUID().uuidString, projectName: "Viejo",
                                createdAt: "2026-07-16T12:00:00Z")
        manifest.formatVersion = "0.1.2"
        let builder = ScanPackageBuilder(
            manifest: manifest, scene: SyntheticScene.wallCorner(),
            measurements: SyntheticScene.defaultMeasurements(),
            objectModelUSDZ: Data("x".utf8))
        let members = try builder.members()
        #expect(members["object_model.usdz"] == nil)   // member stripped
        let decoded = try JSONDecoder().decode(Manifest.self, from: members["manifest.json"]!)
        #expect(decoded.objectModelFile == nil)        // pointer stripped too
    }

    @Test func packageWithoutModelHasNeitherMemberNorPointer() throws {
        let (data, _) = try packageData()
        let entries = try SimpleZip.entries(from: data)
        #expect(entries["object_model.usdz"] == nil)
        let manifest = try JSONDecoder().decode(Manifest.self, from: entries["manifest.json"]!)
        #expect(manifest.objectModelFile == nil)
        #expect(try ScanPackageImporter.imported(from: data).objectModelUSDZ == nil)
    }

    @Test func adoptRestoresThePreviewModelFromTheDownloadedUSDZ() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("adopt-usdz-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ProjectStore(fileURL: dir.appendingPathComponent("projects.json"))
        let model = await AppModel(store: store)

        let usdz = Data("fake-usdz-bytes".utf8)
        let (data, _) = try packageData(usdz: usdz)
        let imported = try ScanPackageImporter.imported(from: data)
        let project = await model.adoptDownloadedScan(imported.savedScan, id: UUID(),
                                                      name: "Con modelo", createdAt: nil,
                                                      objectModelUSDZ: imported.objectModelUSDZ)
        let url = await model.previewModelURL(for: project)
        let restored = try #require(url)
        #expect(try Data(contentsOf: restored) == usdz)
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

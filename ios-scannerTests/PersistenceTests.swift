import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Project & scan persistence")
struct PersistenceTests {

    private func tempStore() -> (ProjectStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pstore-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (ProjectStore(fileURL: dir.appendingPathComponent("projects.json")), dir)
    }

    @Test func engineRoundTripsAndLegacyJSONDecodes() throws {
        let (store, dir) = tempStore()
        // The chosen engine persists and round-trips.
        let project = ScanProject(name: "Sala", scanType: .corner, engine: .roomPlan)
        store.add(project)
        let reloaded = store.load().first { $0.id == project.id }
        #expect(reloaded?.engine == .roomPlan)

        // Pre-redesign JSON (no `engine` key) still decodes; resolvedEngine falls back.
        let legacy = """
        [{"id":"\(UUID().uuidString)","name":"Viejo","scanType":"wall",
          "createdAt":\(Date().timeIntervalSinceReferenceDate)}]
        """
        let legacyURL = dir.appendingPathComponent("legacy.json")
        try Data(legacy.utf8).write(to: legacyURL)
        let old = ProjectStore(fileURL: legacyURL).load()
        #expect(old.count == 1)
        #expect(old.first?.engine == nil)
        #expect(old.first?.resolvedEngine == .mesh)   // .wall → mesh fallback
    }

    @Test func savedSceneRoundTrips() throws {
        let (store, _) = tempStore()
        let project = ScanProject(name: "Cuarto", scanType: .corner)
        store.add(project)

        let scene = SyntheticScene.wallCorner()
        store.saveScan(SavedScan(scene: scene, measurements: Measurements(controls: [])),
                       for: project.id)

        let loaded = store.loadScan(for: project.id)
        #expect(loaded != nil)
        #expect(loaded?.scene.surfaces.count == scene.surfaces.count)
        #expect(loaded?.scene == scene)
    }

    @Test func deletingProjectRemovesItsScene() throws {
        let (store, _) = tempStore()
        let project = ScanProject(name: "Pared", scanType: .wall)
        store.add(project)
        store.saveScan(SavedScan(scene: SyntheticScene.wallCorner(),
                                 measurements: Measurements(controls: [])), for: project.id)
        #expect(store.loadScan(for: project.id) != nil)

        let remaining = store.delete(project)
        #expect(remaining.isEmpty)
        #expect(store.loadScan(for: project.id) == nil)   // scene file dropped too
    }

    @Test func updateRenamesInPlace() throws {
        let (store, _) = tempStore()
        var project = ScanProject(name: "Viejo", scanType: .free)
        store.add(project)
        project.name = "Nuevo"
        let all = store.update(project)
        #expect(all.first(where: { $0.id == project.id })?.name == "Nuevo")
        #expect(all.count == 1)
    }
}

import Foundation

/// Minimal local persistence for scan projects: a JSON file in the app's
/// Application Support directory. No backend, no accounts (out of scope for MVP).
public final class ProjectStore {

    private let fileURL: URL
    private let scansDir: URL
    private let previewsDir: URL
    private let queue = DispatchQueue(label: "ProjectStore")

    public init(fileURL: URL? = nil) {
        let base: URL
        if let fileURL {
            self.fileURL = fileURL
            base = fileURL.deletingLastPathComponent()
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            self.fileURL = base.appendingPathComponent("projects.json")
        }
        self.scansDir = base.appendingPathComponent("scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: scansDir, withIntermediateDirectories: true)
        self.previewsDir = base.appendingPathComponent("previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: previewsDir, withIntermediateDirectories: true)
    }

    public func load() -> [ScanProject] {
        queue.sync {
            guard let data = try? Data(contentsOf: fileURL) else { return [] }
            return (try? JSONDecoder().decode([ScanProject].self, from: data)) ?? []
        }
    }

    public func save(_ projects: [ScanProject]) {
        queue.sync {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            if let data = try? encoder.encode(projects) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    @discardableResult
    public func add(_ project: ScanProject) -> [ScanProject] {
        var all = load()
        all.append(project)
        save(all)
        return all
    }

    /// Replace a project in place (rename, updated scan flags…).
    @discardableResult
    public func update(_ project: ScanProject) -> [ScanProject] {
        var all = load()
        if let i = all.firstIndex(where: { $0.id == project.id }) { all[i] = project }
        save(all)
        return all
    }

    @discardableResult
    public func delete(_ project: ScanProject) -> [ScanProject] {
        var all = load()
        all.removeAll { $0.id == project.id }
        save(all)
        deleteScan(for: project.id)   // also drop the persisted scene
        return all
    }

    // MARK: - Per-project scan (scene + measurements)

    private func scanURL(_ id: UUID) -> URL {
        scansDir.appendingPathComponent("\(id.uuidString).json")
    }

    public func saveScan(_ scan: SavedScan, for id: UUID) {
        queue.sync {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            if let data = try? encoder.encode(scan) {
                try? data.write(to: scanURL(id), options: .atomic)
            }
        }
    }

    public func loadScan(for id: UUID) -> SavedScan? {
        queue.sync {
            guard let data = try? Data(contentsOf: scanURL(id)) else { return nil }
            return try? JSONDecoder().decode(SavedScan.self, from: data)
        }
    }

    public func deleteScan(for id: UUID) {
        queue.sync { try? FileManager.default.removeItem(at: scanURL(id)) }
    }

    // MARK: - Preview model (RoomPlan USDZ, local preview only)

    /// Moves a freshly exported USDZ into the store and returns its RELATIVE filename
    /// (goes into `ScanProject.previewModelFilename` — never an absolute URL; the
    /// sandbox container moves across installs).
    @discardableResult
    public func savePreviewModel(from tempURL: URL, for id: UUID) -> String? {
        queue.sync {
            let filename = "\(id.uuidString).usdz"
            let dest = previewsDir.appendingPathComponent(filename)
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: tempURL, to: dest)
                return filename
            } catch { return nil }
        }
    }

    public func previewModelURL(filename: String) -> URL? {
        let url = previewsDir.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func deletePreviewModel(filename: String) {
        queue.sync { try? FileManager.default.removeItem(at: previewsDir.appendingPathComponent(filename)) }
    }
}

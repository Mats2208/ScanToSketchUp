import Foundation
import CryptoKit

/// Reads a `.scanpkg` back into domain models — the inverse of `ScanPackageBuilder`.
/// Used to re-hydrate a cloud-only scan on this device (download → local project),
/// so it can be reviewed, shared and exported again like any local scan.
///
/// Only STORE zips are supported (`SimpleZip`), which is every package this app has
/// ever uploaded — a cloud round-trip always reads back. A package produced by some
/// other tool with compression fails with a clear error instead of garbage.
public enum ScanPackageImporter {

    public struct Imported {
        public let savedScan: SavedScan
        /// From `manifest.json`; falls back to "Escaneo" when the manifest is absent.
        public let projectName: String
        /// Parsed from the manifest's ISO-8601 `createdAt`, when present.
        public let createdAt: Date?
        /// The scan's native USDZ model (CP-0004, 0.1.3) when the package ships one —
        /// restores the polished 3D preview after a cloud round-trip.
        public let objectModelUSDZ: Data?
    }

    public enum ImportError: Error, CustomStringConvertible {
        case checksumMismatch
        case missingMember(String)
        case malformedMember(String)
        public var description: String {
            switch self {
            case .checksumMismatch: return "El paquete descargado está corrupto (SHA-256 no coincide)."
            case .missingMember(let m): return "El paquete no contiene \(m)."
            case .malformedMember(let m): return "No se pudo leer \(m) del paquete."
            }
        }
    }

    /// Parses `.scanpkg` bytes into a `SavedScan` (+ manifest name/date). When
    /// `expectedSHA256` is given (the cloud row's hash), the bytes are verified first.
    public static func imported(from data: Data, expectedSHA256: String? = nil) throws -> Imported {
        if let expected = expectedSHA256, !expected.isEmpty {
            let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hex == expected.lowercased() else { throw ImportError.checksumMismatch }
        }

        let entries: [String: Data]
        do { entries = try SimpleZip.entries(from: data) }
        catch { throw ImportError.malformedMember("el archivo ZIP") }

        guard let sceneData = entries["scene.json"] else { throw ImportError.missingMember("scene.json") }
        guard let measurementsData = entries["measurements.json"] else {
            throw ImportError.missingMember("measurements.json")
        }

        let scene: Scene
        do { scene = try JSONDecoder().decode(Scene.self, from: sceneData) }
        catch { throw ImportError.malformedMember("scene.json") }
        let measurements: Measurements
        do { measurements = try JSONDecoder().decode(Measurements.self, from: measurementsData) }
        catch { throw ImportError.malformedMember("measurements.json") }

        // Manifest is nice-to-have (name + date + model pointer); a package without
        // one still opens.
        var projectName = "Escaneo"
        var createdAt: Date?
        var usdz: Data?
        if let manifestData = entries["manifest.json"],
           let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData) {
            if !manifest.projectName.isEmpty { projectName = manifest.projectName }
            createdAt = CloudDate.parse(manifest.createdAt)
            if let modelFile = manifest.objectModelFile { usdz = entries[modelFile] }
        }
        usdz = usdz ?? entries["object_model.usdz"]   // pointer-less packages still count

        return Imported(savedScan: SavedScan(scene: scene, measurements: measurements),
                        projectName: projectName, createdAt: createdAt, objectModelUSDZ: usdz)
    }
}

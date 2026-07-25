import Foundation
import CryptoKit

/// Assembles a `.scanpkg` (a ZIP with a custom extension) in the app sandbox from
/// domain models, verifies that all required members are present, and reports the
/// package's SHA-256. Used by both the synthetic vertical slice and (later) the
/// real ARKit pipeline — the contract is validated before LiDAR exists.
public struct ScanPackageBuilder {

    public struct Package {
        public let url: URL
        public let sha256: String
        public let byteCount: Int
        /// Optional `<name>.scanpkg.sha256` integrity sidecar written next to the package.
        public let sidecarURL: URL?
    }

    public enum BuildError: Error, CustomStringConvertible {
        case missingMembers([String])
        public var description: String {
            switch self {
            case .missingMembers(let m): return "Package is missing required members: \(m)"
            }
        }
    }

    public static let requiredMembers = [
        "manifest.json", "scene.json", "measurements.json", "reference_mesh.ply",
    ]

    /// The first `.scanpkg` version whose scene schema includes `openings` (CP-0001).
    /// Until the frozen version reaches it, we strip `openings` from the exported
    /// `scene.json` so packages stay valid against the current schema — the app still
    /// shows detected openings in-memory; they just don't ship in the file yet.
    static let openingsSinceVersion = "0.1.1"
    /// The first version whose surface schema includes `polygonM` (CP-0005).
    static let polygonSinceVersion = "0.1.2"
    /// The first version with the optional `object_model.usdz` member (CP-0004).
    static let objectModelSinceVersion = "0.1.3"

    /// Drop fields the scene's `formatVersion` isn't allowed to emit yet, so a scene tagged
    /// with an older version stays valid against that version's schema.
    static func contractClamped(_ scene: Scene) -> Scene {
        var clamped = scene
        if !clamped.openings.isEmpty,
           clamped.formatVersion.compare(openingsSinceVersion, options: .numeric) == .orderedAscending {
            clamped.openings = []
        }
        if clamped.formatVersion.compare(polygonSinceVersion, options: .numeric) == .orderedAscending {
            clamped.surfaces = clamped.surfaces.map { s in
                guard s.polygonM != nil else { return s }
                var c = s; c.polygonM = nil; return c
            }
        }
        return clamped
    }

    public var manifest: Manifest
    public var scene: Scene
    public var measurements: Measurements
    public var previewPNG: Data?
    /// The scan's native USDZ model (RoomPlan export), shipped as the optional
    /// `object_model.usdz` member (CP-0004, 0.1.3) so the app can restore its 3D
    /// preview after a cloud round-trip. `nil` (mesh scans, no preview) = no member.
    public var objectModelUSDZ: Data?

    public init(manifest: Manifest, scene: Scene, measurements: Measurements,
                previewPNG: Data? = nil, objectModelUSDZ: Data? = nil) {
        self.manifest = manifest
        self.scene = scene
        self.measurements = measurements
        self.previewPNG = previewPNG
        self.objectModelUSDZ = objectModelUSDZ
    }

    /// Build the in-memory member map (arcname -> bytes).
    public func members() throws -> [String: Data] {
        var manifest = self.manifest
        // Version gate (same rule as contractClamped): the member and its manifest
        // pointer only ship when the tagged version already includes CP-0004.
        let shipsModel = objectModelUSDZ != nil
            && manifest.formatVersion.compare(Self.objectModelSinceVersion,
                                              options: .numeric) != .orderedAscending
        manifest.objectModelFile = shipsModel ? "object_model.usdz" : nil

        var m: [String: Data] = [
            "manifest.json": try SceneJSONEncoder.manifest(manifest),
            "scene.json": try SceneJSONEncoder.scene(Self.contractClamped(scene)),
            "measurements.json": try SceneJSONEncoder.measurements(measurements),
            "reference_mesh.ply": Data(PLYExporter.makePLY(from: scene).utf8),
        ]
        if let png = previewPNG {
            m["preview.png"] = png
        }
        if shipsModel, let usdz = objectModelUSDZ {
            m["object_model.usdz"] = usdz
        }
        return m
    }

    /// Write the `.scanpkg` to `directory` (defaults to a temporary directory) and
    /// return its URL, SHA-256 and size. Verifies required members first.
    @discardableResult
    public func build(in directory: URL? = nil, fileName: String? = nil,
                      writeSidecar: Bool = true) throws -> Package {
        let members = try members()
        let missing = Self.requiredMembers.filter { members[$0] == nil }
        guard missing.isEmpty else { throw BuildError.missingMembers(missing) }

        let entries = members
            .sorted { $0.key < $1.key }
            .map { SimpleZip.Entry(name: $0.key, data: $0.value) }
        let archive = SimpleZip.archive(entries)

        let dir = directory ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let baseName = fileName ?? sanitized(manifest.projectName)
        let pkgName = baseName.appending(".scanpkg")
        let url = dir.appendingPathComponent(pkgName)
        try archive.write(to: url, options: .atomic)

        let digest = SHA256.hash(data: archive)
        let hex = digest.map { String(format: "%02x", $0) }.joined()

        // Integrity sidecar in sha256sum format: "<hex>  <filename>\n" (see SCANPKG_SPEC 1.1).
        var sidecarURL: URL?
        if writeSidecar {
            let sidecar = dir.appendingPathComponent(pkgName + ".sha256")
            try "\(hex)  \(pkgName)\n".data(using: .utf8)?.write(to: sidecar, options: .atomic)
            sidecarURL = sidecar
        }
        return Package(url: url, sha256: hex, byteCount: archive.count, sidecarURL: sidecarURL)
    }

    private func sanitized(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let cleaned = String(name.unicodeScalars.filter { allowed.contains($0) })
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "-")
        return cleaned.isEmpty ? "scan" : cleaned
    }
}

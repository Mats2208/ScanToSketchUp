import Foundation

/// How a value was obtained. Mirrors the schema enum.
public enum ScanSource: String, Codable {
    case measured
    case inferred
    case manual
}

public enum SurfaceType: String, Codable {
    case wall
    case floor
    case ceiling
    case surface
}

public enum ScanType: String, Codable, CaseIterable, Identifiable, Hashable {
    case wall
    case corner
    case technical
    case free

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wall: return "Pared"
        case .corner: return "Esquina"
        case .technical: return "Área técnica"
        case .free: return "Sección libre"
        }
    }

    public var systemImage: String {
        switch self {
        case .wall: return "rectangle.portrait"
        case .corner: return "cube"
        case .technical: return "pipe.and.drop"
        case .free: return "scribble.variable"
        }
    }
}

/// The capture engine a project scans with. Chosen once at creation (see
/// `NewProjectSheet`) — the app keeps only these two after the redesign.
public enum ScanEngine: String, Codable, CaseIterable, Identifiable, Hashable {
    /// Apple RoomPlan: parametric interior (walls, windows, doors). Preferred.
    case roomPlan
    /// ARKit LiDAR mesh: exterior wall or loose section.
    case mesh

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .roomPlan: return "Escanear cuarto"
        case .mesh: return "Malla avanzada"
        }
    }

    public var subtitle: String {
        switch self {
        case .roomPlan: return "Interiores: detecta paredes, ventanas y puertas."
        case .mesh: return "Pared exterior o sección suelta, con LiDAR."
        }
    }

    public var systemImage: String {
        switch self {
        case .roomPlan: return "cube.transparent"     // 3D room / space
        case .mesh: return "camera.viewfinder"        // LiDAR capture
        }
    }

    /// Visual/profile category to seed a new project (drives the mesh scanner's
    /// `ScanFlowProfile` and current per-type styling).
    var defaultScanType: ScanType {
        switch self {
        case .roomPlan: return .corner
        case .mesh: return .wall
        }
    }
}

// MARK: - Scene

public struct CoordinateSystem: Codable, Equatable {
    public var handedness: String = "right"
    public var xSemantic: String = "wall-horizontal"
    public var ySemantic: String = "wall-outward"
    public var zSemantic: String = "up"

    public init() {}
    public static let standard = CoordinateSystem()
}

public struct Surface: Codable, Identifiable, Equatable {
    public var id: String
    public var type: SurfaceType
    public var originM: Vector3
    public var normal: Vector3
    public var uAxis: Vector3
    public var vAxis: Vector3
    public var widthM: Double
    public var heightM: Double
    public var thicknessM: Double
    public var source: ScanSource
    public var confidence: Double
    /// True outline for a non-rectangular floor/wall — an ordered ring of coplanar points
    /// in the scene frame (CP-0005, 0.1.2). `nil` for rectangular surfaces (the vast
    /// majority), which fall back to the `widthM`×`heightM` rectangle. Synthesized Codable
    /// omits the key when nil, so rectangular packages stay byte-clean and 0.1.1-shaped.
    public var polygonM: [Vector3]?

    public init(id: String, type: SurfaceType, originM: Vector3, normal: Vector3,
                uAxis: Vector3, vAxis: Vector3, widthM: Double, heightM: Double,
                thicknessM: Double, source: ScanSource, confidence: Double,
                polygonM: [Vector3]? = nil) {
        self.id = id; self.type = type; self.originM = originM; self.normal = normal
        self.uAxis = uAxis; self.vAxis = vAxis; self.widthM = widthM; self.heightM = heightM
        self.thicknessM = thicknessM; self.source = source; self.confidence = confidence
        self.polygonM = polygonM
    }
}

public struct ProxyObject: Codable, Identifiable, Equatable {
    public var id: String
    public var type: String
    public var centerM: Vector3
    public var xAxis: Vector3
    public var yAxis: Vector3
    public var zAxis: Vector3
    public var dimensionsM: Vector3
    public var source: ScanSource
    public var confidence: Double

    public init(id: String, type: String = "unknown_box", centerM: Vector3,
                xAxis: Vector3, yAxis: Vector3, zAxis: Vector3, dimensionsM: Vector3,
                source: ScanSource, confidence: Double) {
        self.id = id; self.type = type; self.centerM = centerM
        self.xAxis = xAxis; self.yAxis = yAxis; self.zAxis = zAxis
        self.dimensionsM = dimensionsM; self.source = source; self.confidence = confidence
    }
}

/// Kind of a wall opening. Mirrors the CP-0001 `openings[].type` enum.
public enum OpeningType: String, Codable {
    case window
    case door
    case opening
}

/// A window / door / opening cut into a wall. Oriented rectangle in the same scene
/// frame as `Surface` (right-handed, `cross(uAxis, vAxis) == normal`), plus a
/// `hostSurfaceId` hint pointing at the wall it belongs to. See CP-0001 in
/// `shared/docs/CONTRACT_CHANGE_PROPOSALS.md`. Additive contract field (0.1.1).
public struct Opening: Codable, Identifiable, Equatable {
    public var id: String
    public var type: OpeningType
    public var hostSurfaceId: String
    public var originM: Vector3
    public var normal: Vector3
    public var uAxis: Vector3
    public var vAxis: Vector3
    public var widthM: Double
    public var heightM: Double
    public var source: ScanSource
    public var confidence: Double

    public init(id: String, type: OpeningType, hostSurfaceId: String, originM: Vector3,
                normal: Vector3, uAxis: Vector3, vAxis: Vector3, widthM: Double,
                heightM: Double, source: ScanSource, confidence: Double) {
        self.id = id; self.type = type; self.hostSurfaceId = hostSurfaceId
        self.originM = originM; self.normal = normal; self.uAxis = uAxis; self.vAxis = vAxis
        self.widthM = widthM; self.heightM = heightM; self.source = source
        self.confidence = confidence
    }
}

public struct Scene: Codable, Equatable {
    public var formatVersion: String = ScanPkg.formatVersion
    public var units: String = "meters"
    public var coordinateSystem: CoordinateSystem = .standard
    public var originM: Vector3 = .zero
    public var surfaces: [Surface]
    public var objects: [ProxyObject]
    /// Wall openings (windows/doors). Empty until the CP-0001 (`0.1.1`) contract lands;
    /// omitted from `scene.json` when empty so `0.1.0` packages stay schema-valid.
    public var openings: [Opening]

    public init(originM: Vector3 = .zero, surfaces: [Surface], objects: [ProxyObject],
                openings: [Opening] = []) {
        self.originM = originM
        self.surfaces = surfaces
        self.objects = objects
        self.openings = openings
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, units, coordinateSystem, originM, surfaces, objects, openings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(String.self, forKey: .formatVersion)
        units = try c.decode(String.self, forKey: .units)
        coordinateSystem = try c.decode(CoordinateSystem.self, forKey: .coordinateSystem)
        originM = try c.decode(Vector3.self, forKey: .originM)
        surfaces = try c.decode([Surface].self, forKey: .surfaces)
        objects = try c.decode([ProxyObject].self, forKey: .objects)
        openings = try c.decodeIfPresent([Opening].self, forKey: .openings) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(units, forKey: .units)
        try c.encode(coordinateSystem, forKey: .coordinateSystem)
        try c.encode(originM, forKey: .originM)
        try c.encode(surfaces, forKey: .surfaces)
        try c.encode(objects, forKey: .objects)
        // Omit when empty so existing 0.1.0 packages (and the frozen schema) stay valid.
        if !openings.isEmpty { try c.encode(openings, forKey: .openings) }
    }
}

// MARK: - Manifest

public struct Generator: Codable, Equatable {
    public var name: String
    public var version: String
    public init(name: String = "ScanToSketchUp iOS", version: String = ScanPkg.formatVersion) {
        self.name = name; self.version = version
    }
}

public struct Manifest: Codable, Equatable {
    public var format: String = "scanpkg"
    public var formatVersion: String = ScanPkg.formatVersion
    public var scanId: String
    public var projectName: String
    public var createdAt: String
    public var units: String = "meters"
    public var status: String
    public var sceneFile: String = "scene.json"
    public var meshFile: String = "reference_mesh.ply"
    public var measurementsFile: String = "measurements.json"
    public var previewFile: String? = "preview.png"
    /// Optional native USDZ model pointer (CP-0004, 0.1.3) — present only when the
    /// `object_model.usdz` member ships in the package. Synthesized Codable omits it
    /// when nil, so packages without a model stay byte-identical to 0.1.2 manifests.
    public var objectModelFile: String?
    public var generator: Generator = Generator()

    public init(scanId: String, projectName: String, createdAt: String, status: String = "complete") {
        self.scanId = scanId
        self.projectName = projectName
        self.createdAt = createdAt
        self.status = status
    }
}

// MARK: - Measurements

public enum VerificationStatus: String, Codable {
    case pending
    case verified
    case failed
}

public struct ControlMeasurement: Codable, Identifiable, Equatable {
    public var id: String
    public var label: String
    public var pointAM: Vector3?
    public var pointBM: Vector3?
    public var capturedM: Double
    public var realM: Double?
    public var absoluteErrorM: Double?
    public var percentError: Double?
    public var verificationStatus: VerificationStatus

    public init(id: String, label: String, capturedM: Double,
                pointAM: Vector3? = nil, pointBM: Vector3? = nil) {
        self.id = id; self.label = label; self.capturedM = capturedM
        self.pointAM = pointAM; self.pointBM = pointBM
        self.verificationStatus = .pending
    }
}

public struct ScaleCorrection: Codable, Equatable {
    public var originalValueM: Double
    public var realValueM: Double
    public var correctionFactor: Double
    public var confirmedBy: String
    public var confirmedAt: String
    public var applied: Bool
}

public struct Measurements: Codable, Equatable {
    public var formatVersion: String = ScanPkg.formatVersion
    public var units: String = "meters"
    public var controls: [ControlMeasurement]
    public var scaleCorrection: ScaleCorrection?

    public init(controls: [ControlMeasurement], scaleCorrection: ScaleCorrection? = nil) {
        self.controls = controls
        self.scaleCorrection = scaleCorrection
    }
}

// MARK: - Domain project (persistence)

public struct ScanProject: Codable, Identifiable, Equatable, Hashable {
    public var id: UUID
    public var name: String
    public var scanType: ScanType
    public var createdAt: Date
    /// Last time the project (name or scan) changed. Optional for backward compat.
    public var updatedAt: Date?
    /// When a real scan was last saved. `nil` = created but not scanned yet.
    public var scannedAt: Date?
    /// Capture engine chosen at creation. Optional for backward compat — old
    /// projects (pre-redesign) decode `nil`; `resolvedEngine` falls back sensibly.
    public var engine: ScanEngine?
    /// Hidden from the Inicio "Recientes" list (not from the Biblioteca). Optional for
    /// backward compat — missing key decodes as `nil` (== not hidden).
    public var hiddenFromRecents: Bool?
    /// RoomPlan's own USDZ (parametric model) saved locally for a polished 3D preview.
    /// A RELATIVE filename in the store's `previews/` dir. Not in the `.scanpkg`, never
    /// uploaded. `nil` for Mesh scans (they use the SceneKit preview).
    public var previewModelFilename: String?

    public init(id: UUID = UUID(), name: String, scanType: ScanType, createdAt: Date = Date(),
                updatedAt: Date? = nil, scannedAt: Date? = nil,
                engine: ScanEngine? = nil, hiddenFromRecents: Bool? = nil,
                previewModelFilename: String? = nil) {
        self.id = id; self.name = name; self.scanType = scanType; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.scannedAt = scannedAt
        self.engine = engine; self.hiddenFromRecents = hiddenFromRecents
        self.previewModelFilename = previewModelFilename
    }

    /// The engine to scan with, with a fallback for legacy projects: `.corner`
    /// seeded projects were RoomPlan, everything else defaults to mesh.
    public var resolvedEngine: ScanEngine { engine ?? (scanType == .corner ? .roomPlan : .mesh) }

    /// True once a real scan has been captured and saved.
    public var hasScan: Bool { scannedAt != nil }

    /// True if the user chose to hide this from Inicio's Recientes.
    public var isHiddenFromRecents: Bool { hiddenFromRecents ?? false }
}

/// The persisted result of a scan: the normalized scene + control measurements. The
/// dense raw LiDAR mesh is intentionally NOT persisted (huge, debug-only, ephemeral).
public struct SavedScan: Codable, Equatable {
    public var scene: Scene
    public var measurements: Measurements
    public init(scene: Scene, measurements: Measurements) {
        self.scene = scene; self.measurements = measurements
    }
}

public enum ScanPkg {
    /// `0.1.1` adds `openings[]` (CP-0001). `0.1.2` adds the optional `surface.polygonM`
    /// outline for non-rectangular floors/walls (CP-0005). `0.1.3` adds the optional
    /// `object_model.usdz` member + `manifest.objectModelFile` (CP-0004, reopened
    /// 2026-07-16). All additive over `0.1.0`; consumers accept any `0.x`.
    public static let formatVersion = "0.1.3"
}

import Foundation

/// Framework-free description of an Apple RoomPlan `CapturedRoom`, decomposed so the
/// scene mapper (`RoomPlanSceneBuilder`) stays pure and unit-testable **off-device**
/// (no `RoomPlan` / `simd` import here). A thin device-only adapter fills these from
/// the real `CapturedRoom`; the mapper never sees ARKit/RoomPlan types.
///
/// All geometry is in RoomPlan world space: right-handed, **Y-up**. Each element is an
/// oriented rectangle described by its centroid and the three normalized columns of the
/// RoomPlan transform (width dir, height dir, normal) plus `[width, height, thickness]`.
public struct CapturedRoomDTO: Equatable {

    public enum SurfaceKind: String, Equatable {
        case wall
        case floor
        case window
        case door
        case opening
    }

    /// One oriented rectangle (wall / floor / window / door / opening).
    public struct Element: Equatable, Identifiable {
        public var id: String
        public var kind: SurfaceKind
        /// Rectangle centroid (RoomPlan world, meters, Y-up).
        public var center: Vector3
        /// Width direction — RoomPlan transform column 0 (unit).
        public var xAxis: Vector3
        /// Height direction — RoomPlan transform column 1 (unit).
        public var yAxis: Vector3
        /// Surface normal — RoomPlan transform column 2 (unit).
        public var zAxis: Vector3
        /// `[width, height, thickness]` in meters (RoomPlan `dimensions`).
        public var dimensions: Vector3
        public var confidence: Double
        /// True outline (world space, Y-up) when the surface is meaningfully
        /// non-rectangular (RoomPlan `polygonCorners`, iOS 17). `nil` for plain rectangles;
        /// the mapper then emits only the bounding rectangle. Adapter-populated, off-device
        /// tests set it directly. See CP-0005.
        public var polygonWorld: [Vector3]?

        public init(id: String, kind: SurfaceKind, center: Vector3, xAxis: Vector3,
                    yAxis: Vector3, zAxis: Vector3, dimensions: Vector3, confidence: Double,
                    polygonWorld: [Vector3]? = nil) {
            self.id = id; self.kind = kind; self.center = center
            self.xAxis = xAxis; self.yAxis = yAxis; self.zAxis = zAxis
            self.dimensions = dimensions; self.confidence = confidence
            self.polygonWorld = polygonWorld
        }

        /// The four world-space corners of the rectangle, from the centroid + half extents.
        public var worldCorners: [Vector3] {
            let hu = xAxis * (dimensions.x / 2)
            let hv = yAxis * (dimensions.y / 2)
            return [center - hu - hv, center + hu - hv, center + hu + hv, center - hu + hv]
        }
    }

    /// A detected furniture object (RoomPlan `CapturedRoom.Object`).
    public struct ObjectDTO: Equatable, Identifiable {
        public var id: String
        /// RoomPlan category raw string (e.g. "table", "chair", "storage").
        public var category: String
        public var center: Vector3
        public var xAxis: Vector3
        public var yAxis: Vector3
        public var zAxis: Vector3
        public var dimensions: Vector3
        public var confidence: Double

        public init(id: String, category: String, center: Vector3, xAxis: Vector3,
                    yAxis: Vector3, zAxis: Vector3, dimensions: Vector3, confidence: Double) {
            self.id = id; self.category = category; self.center = center
            self.xAxis = xAxis; self.yAxis = yAxis; self.zAxis = zAxis
            self.dimensions = dimensions; self.confidence = confidence
        }
    }

    public var walls: [Element]
    public var floors: [Element]
    public var windows: [Element]
    public var doors: [Element]
    public var openings: [Element]
    public var objects: [ObjectDTO]
    /// World up in RoomPlan space (normally `(0, 1, 0)`).
    public var up: Vector3

    public init(walls: [Element] = [], floors: [Element] = [], windows: [Element] = [],
                doors: [Element] = [], openings: [Element] = [], objects: [ObjectDTO] = [],
                up: Vector3 = Vector3(0, 1, 0)) {
        self.walls = walls; self.floors = floors; self.windows = windows
        self.doors = doors; self.openings = openings; self.objects = objects; self.up = up
    }
}

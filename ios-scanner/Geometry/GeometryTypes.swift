import Foundation

/// A 3D vector in meters (or a unit axis/normal). Encoded in JSON as `[x, y, z]`
/// to match the `.scanpkg` schema. No ARKit dependency — pure math, testable off-device.
public struct Vector3: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vector3(0, 0, 0)
    public static let unitX = Vector3(1, 0, 0)
    public static let unitY = Vector3(0, 1, 0)
    public static let unitZ = Vector3(0, 0, 1)

    // MARK: - Array-form Codable (matches JSON `[x, y, z]`)
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(Double.self)
        y = try c.decode(Double.self)
        z = try c.decode(Double.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x)
        try c.encode(y)
        try c.encode(z)
    }

    public var array: [Double] { [x, y, z] }
}

public extension Vector3 {
    static func + (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: Vector3, b: Vector3) -> Vector3 { Vector3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (a: Vector3, s: Double) -> Vector3 { Vector3(a.x * s, a.y * s, a.z * s) }

    func dot(_ b: Vector3) -> Double { x * b.x + y * b.y + z * b.z }

    func cross(_ b: Vector3) -> Vector3 {
        Vector3(
            y * b.z - z * b.y,
            z * b.x - x * b.z,
            x * b.y - y * b.x
        )
    }

    var length: Double { (dot(self)).squareRoot() }

    /// Unit vector. Returns `self` unchanged if the length is ~0 (degenerate).
    func normalized() -> Vector3 {
        let len = length
        guard len > 1e-12 else { return self }
        return self * (1.0 / len)
    }

    func isUnit(tolerance: Double = 1e-6) -> Bool { abs(length - 1.0) <= tolerance }

    func isOrthogonal(to b: Vector3, tolerance: Double = 1e-6) -> Bool {
        abs(dot(b)) <= tolerance
    }

    func distance(to b: Vector3) -> Double { (self - b).length }
}

/// Nearest-rank percentile over unsorted values, `p` in 0...1. Used for outlier-robust
/// extents/anchors: on small samples (synthetic tests) it degrades gracefully to
/// min/max, on dense LiDAR data it ignores the stray triangles that would otherwise
/// stretch a wall or sink the floor.
public func percentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let clamped = min(max(p, 0), 1)
    let index = Int((clamped * Double(sorted.count - 1)).rounded())
    return sorted[index]
}

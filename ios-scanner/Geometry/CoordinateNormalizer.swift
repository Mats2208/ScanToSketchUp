import Foundation

/// Converts geometry from a source basis (e.g. ARKit's Y-up, right-handed world)
/// into the frozen `.scanpkg` export frame: right-handed, Z-up, X along the main
/// wall, Y outward from it, with a chosen origin.
///
/// The transform is expressed only as an origin + three orthonormal axes, never as
/// a raw 4x4 matrix, to avoid handedness/column-order ambiguity for the Windows
/// consumer (see RISKS.md R1). This type has **no ARKit dependency** and is fully
/// unit-testable.
public struct CoordinateNormalizer {

    /// Target orthonormal basis expressed in source coordinates.
    public struct Basis: Equatable {
        public let origin: Vector3
        public let xAxis: Vector3   // wall-horizontal
        public let yAxis: Vector3   // wall-outward
        public let zAxis: Vector3   // up

        public init(origin: Vector3, xAxis: Vector3, yAxis: Vector3, zAxis: Vector3) {
            self.origin = origin; self.xAxis = xAxis; self.yAxis = yAxis; self.zAxis = zAxis
        }
    }

    public let basis: Basis

    public init(basis: Basis) {
        self.basis = basis
    }

    /// Build a normalized basis from the main wall's horizontal direction, the
    /// up direction (against gravity), and an origin — all in source coordinates.
    ///
    /// `zAxis` = up (normalized). `xAxis` = component of `wallHorizontal`
    /// orthogonal to up (normalized). `yAxis` = zAxis x xAxis, giving a
    /// right-handed basis with Y pointing outward from the wall.
    public static func makeBasis(origin: Vector3,
                                 wallHorizontal: Vector3,
                                 up: Vector3) -> Basis {
        let z = up.normalized()
        // Remove any vertical component from the wall direction so X is truly horizontal.
        let xRaw = wallHorizontal - z * wallHorizontal.dot(z)
        let x = xRaw.normalized()
        let y = z.cross(x).normalized()   // right-handed: X x Y = Z  <=>  Y = Z x X
        return Basis(origin: origin, xAxis: x, yAxis: y, zAxis: z)
    }

    /// Transform a point from source coordinates into the normalized frame.
    public func point(_ p: Vector3) -> Vector3 {
        let d = p - basis.origin
        return Vector3(d.dot(basis.xAxis), d.dot(basis.yAxis), d.dot(basis.zAxis))
    }

    /// Transform a direction (axis/normal) — rotation only, no translation.
    public func direction(_ v: Vector3) -> Vector3 {
        Vector3(v.dot(basis.xAxis), v.dot(basis.yAxis), v.dot(basis.zAxis))
    }

    /// True when the basis is orthonormal and right-handed.
    public func isValid(tolerance: Double = 1e-6) -> Bool {
        let x = basis.xAxis, y = basis.yAxis, z = basis.zAxis
        guard x.isUnit(tolerance: tolerance),
              y.isUnit(tolerance: tolerance),
              z.isUnit(tolerance: tolerance),
              x.isOrthogonal(to: y, tolerance: tolerance),
              x.isOrthogonal(to: z, tolerance: tolerance),
              y.isOrthogonal(to: z, tolerance: tolerance) else { return false }
        let cross = x.cross(y)
        return cross.distance(to: z) <= tolerance * 10
    }
}
